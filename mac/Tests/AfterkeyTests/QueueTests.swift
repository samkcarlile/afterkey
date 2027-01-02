import AfterkeyKit
import Foundation
import Synchronization
import Testing
@testable import Afterkey

private final class NoteEngine: TranscriptionEngine {
    let calls = Mutex(0)
    var count: Int { calls.withLock { $0 } }

    func transcribe(_ wav: URL, progress: @Sendable (Double) -> Void) throws -> [PianoNote] {
        calls.withLock { $0 += 1 }
        progress(0.5)
        return [PianoNote(pitch: 60, start: 0, end: 0.2, velocity: 85)]
    }
}

func queueClient(_ store: URL, runtime: Runtime = testRuntime,
                 engine: any TranscriptionEngine = NoteEngine()) throws -> Client {
    let scheduler = try Scheduler(library: runtime.open(store), engine: engine, revision: runtime.revision)
    return Client(store: store, runtime: runtime, scheduler: scheduler)
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(10)
    while !condition() {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor @Test
func batchSkipsDuplicateAndContinuesPastBadInput() async throws {
    let store = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let engine = NoteEngine()
    let client = try queueClient(store, engine: engine)
    let queue = JobQueue(client: client)
    let good = testRuntime.samples.appending(path: "60.mp3")
    let second = testRuntime.samples.appending(path: "63.mp3")
    queue.start()
    queue.enqueue([store.appending(path: "bad"), good, good, second])
    #expect(queue.items.map(\.stage) == ["Queued", "Queued · next", "Queued · 3"])
    try await waitUntil { !queue.busy }
    #expect(queue.items.map(\.name) == ["bad"])
    #expect(queue.recents.map(\.result?.noteCount) == [1, 1])
    #expect(queue.reusedID == nil)
    #expect(queue.unread)
    queue.opened()
    #expect(!queue.unread)
    queue.dismiss(try #require(queue.items.first))
    let row = try #require(queue.recents.first)
    queue.run(row)
    queue.run(row)
    queue.closed()
    await queue.finish()
    #expect(queue.reusedID == row.id)
    #expect(queue.unread && queue.items.isEmpty)
    #expect(engine.count == 2)
    #expect(try await client.open().jobs().count == 3)
}

@MainActor @Test
func failedRenderExportsAndRetriesExactResultWithoutInference() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let runtime = Runtime(checkout: root, ffmpeg: testRuntime.ffmpeg)
    let store = root.appending(path: "store")
    let engine = NoteEngine()
    let client = try queueClient(store, runtime: runtime, engine: engine)
    let queue = JobQueue(client: client)
    queue.enqueue([testRuntime.samples.appending(path: "60.mp3")])
    try await waitUntil { !queue.busy }
    let failed = try #require(queue.items.first)
    #expect(failed.failure != nil)
    #expect(try await client.open().jobs().first?.stage == .partial)
    let row = try #require(queue.visibleRecents.first)
    let version = try #require(row.version)
    #expect(Take(row) == nil)
    let delivery = Delivery(client: client, exports: MIDIExport(store: store))
    delivery.select(row)
    let midi = try await delivery.prepare(row)
    #expect(midi.data.starts(with: "MThd".utf8))

    try FileManager.default.createDirectory(at: runtime.samples, withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: testRuntime.samples.appending(path: "60.mp3"),
                                     to: runtime.samples.appending(path: "60.mp3"))
    queue.retry(failed)
    try await waitUntil { !queue.busy }
    #expect(queue.items.isEmpty)
    let repaired = try #require(delivery.selected(in: queue.visibleRecents))
    #expect(Take(repaired)?.result == version.result)
    #expect(try await delivery.prepare(repaired).data == midi.data)
    #expect(engine.count == 1)

    // A newer version finishing mustn't redirect Retry render to that version.
    let scheduler = try await client.writer()
    let next = try await scheduler.submit(row.id, refresh: true)
    for await _ in try await scheduler.updates(next) {}
    let library = try await client.open()
    try FileManager.default.removeItem(at: library.audio(version).piano)
    queue.repair(row)
    await queue.finish()
    #expect(queue.items.isEmpty)
    await delivery.refreshPinned(in: queue.visibleRecents)
    let pinned = try #require(delivery.selected(in: queue.visibleRecents))
    #expect(Take(pinned)?.result == version.result)
    #expect(try library.jobs().last?.version == version)
    #expect(try library.history(row.id).count == 2)
    #expect(engine.count == 2)
    // Replay interruption during that historical repair. Startup should
    // observe the same job and leave both saved transcriptions intact.
    let job = try #require(try library.jobs().last)
    let path = store.appending(path: "jobs/\(job.id).json")
    var snapshot = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
    snapshot["stage"] = "rendering"
    try JSONSerialization.data(withJSONObject: snapshot).write(to: path, options: .atomic)
    try FileManager.default.removeItem(at: library.audio(version).piano)
    let restarted = JobQueue(client: client)
    restarted.start()
    await restarted.finish()
    #expect(restarted.items.isEmpty && restarted.error == nil)
    #expect(try library.job(job.id).stage == .done)
    #expect(try library.history(row.id).count == 2)
    #expect(engine.count == 2)
    _ = try library.audio(version)
}

private final class WaitingEngine: TranscriptionEngine {
    let ready = DispatchSemaphore(value: 0)
    func transcribe(_ wav: URL, progress: @Sendable (Double) -> Void) throws -> [PianoNote] {
        progress(0.5)
        _ = ready.wait(timeout: .now() + 10)
        return []
    }
}

@MainActor @Test
func stopWaitingDetachesWithoutCancellingSharedJob() async throws {
    let store = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let engine = WaitingEngine()
    let client = try queueClient(store, engine: engine)
    let queue = JobQueue(client: client)
    queue.enqueue([testRuntime.samples.appending(path: "60.mp3")])
    let finishing = Task { await queue.finish() }
    try await waitUntil { queue.finishing && queue.items.first?.stage == "Transcribing 45%" }
    queue.stopWaiting()
    await finishing.value
    #expect(!queue.busy)
    let job = try #require(try await client.open().jobs().first)
    #expect(job.stage == .transcribing)
    engine.ready.signal()
    let scheduler = try await client.writer()
    for await _ in try await scheduler.updates(job.id) {}
    #expect(try await scheduler.status(job.id).stage == .done)
}

@MainActor @Test
func retryStartupAfterBusyWriterResumesPendingImport() async throws {
    let store = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let runtime = Runtime(checkout: store, ffmpeg: testRuntime.ffmpeg)
    let client = Client(store: store, runtime: runtime)
    let queue = JobQueue(client: client)
    let library = try await client.open()
    var writer: Scheduler? = try runtime.scheduler(for: library)
    let id = try library.ingest(testRuntime.samples.appending(path: "60.mp3")).id
    let marker = store.appending(path: "afterkey-pending/\(id)")
    try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: marker)
    queue.start()
    try await waitUntil { !queue.busy }
    #expect(queue.error != nil && writer != nil)
    writer = nil
    queue.refresh()
    await queue.finish()
    #expect(queue.error == nil)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    #expect(try library.jobs().map(\.clip) == [id])
    // The intentionally absent engine must be reported for the recovered job.
    #expect(queue.items.first?.failure != nil)
}
