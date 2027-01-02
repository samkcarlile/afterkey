import Foundation
import Synchronization
import Testing
@testable import AfterkeyKit

private final class Scripted: TranscriptionEngine {
    let count = Mutex(0)

    func transcribe(_ wav: URL, progress: @Sendable (Double) -> Void) throws -> [PianoNote] {
        let attempt = count.withLock { $0 += 1; return $0 }
        progress(0.5)
        switch attempt {
        case 1: throw LibraryError("Injected failure")
        case 2:
            for _ in 0..<500 {
                try Task.checkCancellation()
                Thread.sleep(forTimeInterval: 0.01)
            }
            throw LibraryError("Cancellation timed out")
        default: return [PianoNote(pitch: 60, start: 0, end: 0.2, velocity: 70 + attempt)]
        }
    }
}

private func wait(_ scheduler: Scheduler, _ id: String, running: Bool = false) async throws -> JobSnapshot {
    for _ in 0..<600 {
        let item = try await scheduler.status(id)
        if item.stage.terminal || (running && item.progress > 0) { return item }
        try await Task.sleep(for: .milliseconds(20))
    }
    throw LibraryError("Timed out waiting for job")
}

private let checkout = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()

@Test func queueRecoveryAndPinnedExport() async throws {
    let root = URL.temporaryDirectory.appending(path: identifier())
    defer { try? FileManager.default.removeItem(at: root) }
    let runtime = Runtime(checkout: checkout, ffmpeg: URL(filePath: ProcessInfo.processInfo.environment["AFTERKEY_FFMPEG"] ?? "/opt/homebrew/bin/ffmpeg"))
    let library = try runtime.open(root)
    let source = runtime.samples.appending(path: "60.mp3")
    let clip = try library.ingest(source).id
    #expect(try library.ingest(source).id == clip)
    #expect(try library.recordings().count == 1)
    #expect(try library.recording(clip).reimported != nil)
    let engine = Scripted()
    let scheduler = try Scheduler(library: library, engine: engine, revision: "test")
    #expect(throws: LibraryError.self) { try runtime.scheduler(for: library) }
    let orphan = JobSnapshot(id: identifier(), clip: clip, engine: "test", created: Date(), stage: .transcribing)
    try library.persist(orphan)
    #expect(try await scheduler.recover() == [orphan.id])
    #expect(try await wait(scheduler, orphan.id).stage == .failed)
    let retry = try await scheduler.retry(orphan.id)
    #expect(try await wait(scheduler, retry, running: true).stage == .transcribing)
    #expect(try await scheduler.submit(clip) == retry)
    try library.requestCancellation(retry)
    #expect(try await wait(scheduler, retry).stage == .cancelled)
    #expect(try library.history(clip).isEmpty)
    let a = try await wait(scheduler, scheduler.retry(retry))
    let selected = try #require(a.version)
    let midi = try library.midi(selected)
    let audio = try library.audio(selected)
    let b = try await wait(scheduler, scheduler.submit(clip, refresh: true))
    let latest = try #require(b.version)
    #expect(try library.midi(latest) != midi)
    #expect(try library.midi(selected) == midi)
    #expect(try library.audio(selected).piano == audio.piano)
    #expect(try library.history(clip).map(\.version) == [latest, selected])
    let hit = try await wait(scheduler, scheduler.submit(clip))
    #expect(hit.reused && hit.version == latest)
    var interrupted = a
    interrupted.stage = .rendering
    interrupted.version = nil
    try library.persist(interrupted)
    #expect(try await scheduler.recover() == [a.id])
    #expect(try library.job(a.id).version == selected)
    // Corrupt neighbours must not block a different version or job.
    let broken = identifier()
    try Data("bad".utf8).write(to: library.snapshotURL(broken))
    try directory(library.folder(broken))
    try directory(library.destination(Version(clip: clip, result: broken)))
    #expect(try library.recordings().map(\.id) == [clip])
    #expect(try library.history(clip).count == 2)
    #expect(throws: Error.self) { try library.job(broken) }
    try Data("bad".utf8).write(to: library.destination(selected).appending(path: "notes.mid"))
    #expect(try library.midi(selected) == midi)
    let outdated = JobSnapshot(id: identifier(), clip: clip, engine: "old", created: Date())
    try library.persist(outdated)
    #expect(try await scheduler.recover() == [outdated.id])
    #expect(try library.job(outdated.id).stage == .failed)
    #expect(engine.count.withLock { $0 } == 4)
}

@Test func rejectsLegacyStoreAndTraversal() throws {
    let root = URL.temporaryDirectory.appending(path: identifier())
    defer { try? FileManager.default.removeItem(at: root) }
    try directory(root.appending(path: "clips"))
    let runtime = Runtime(checkout: checkout, ffmpeg: root)
    #expect(throws: LibraryError.self) { try runtime.open(root) }
    let library = try runtime.open(root.appending(path: "native"))
    #expect(throws: LibraryError.self) { try library.job("../invalid") }
    #expect(throws: LibraryError.self) { try library.midi(Version(clip: identifier(), result: "../invalid")) }
}

@Test func comparesRepeatsAndReleases() {
    let a = PianoNote(pitch: 60, start: 0, end: 0.1, velocity: 80)
    let b = PianoNote(pitch: 60, start: 0.2, end: 0.3, velocity: 50)
    let c = PianoNote(pitch: 60, start: 0.01, end: 0.3, velocity: 79)
    let diff = Comparison([a, b], [c])
    #expect(diff.matched == 1 && diff.removed == [b] && diff.added.isEmpty)
    #expect(diff.changed.first?.velocity == -1)
}

private final class CountingEngine: TranscriptionEngine {
    let calls = Mutex(0)

    func transcribe(_ wav: URL, progress: @Sendable (Double) -> Void) throws -> [PianoNote] {
        calls.withLock { $0 += 1 }
        progress(0.5)
        return [PianoNote(pitch: 60, start: 0, end: 0.2, velocity: 70)]
    }
}

private func terminal(_ scheduler: Scheduler, _ id: String) async throws -> JobSnapshot {
    var events = [JobSnapshot]()
    for await event in try await scheduler.updates(id) { events.append(event) }
    #expect(events.filter { $0.stage.terminal }.count == 1)
    return try #require(events.last)
}

@Test func renderFailureAndPinnedRecovery() async throws {
    let root = URL.temporaryDirectory.appending(path: identifier())
    defer { try? FileManager.default.removeItem(at: root) }
    let runtime = Runtime(checkout: checkout, ffmpeg: URL(filePath: ProcessInfo.processInfo.environment["AFTERKEY_FFMPEG"] ?? "/opt/homebrew/bin/ffmpeg"))
    let samples = root.appending(path: "missing")
    let library = try Library(root: root, media: Media(ffmpeg: runtime.ffmpeg, samples: samples))
    let source = runtime.samples.appending(path: "60.mp3")
    let clip = try library.ingest(source).id
    let marker = root.appending(path: "afterkey-pending")
    try directory(marker)
    try Data().write(to: marker.appending(path: clip))
    let engine = CountingEngine()
    let scheduler = try Scheduler(library: library, engine: engine, revision: "first")
    let ids = try await scheduler.recover()
    let id = try #require(ids.first)
    #expect(!FileManager.default.fileExists(atPath: marker.appending(path: clip).path))
    async let other = terminal(scheduler, id)
    let partial = try await terminal(scheduler, id)
    let mirror = try await other
    #expect(partial.stage == .partial && mirror.stage == .partial)
    #expect(try library.job(id).stage == .partial)
    // Old snapshots remain retryable, and new snapshots need no diagnostic text.
    var legacy = partial
    legacy.stage = .done
    try library.persist(legacy)
    #expect(try await scheduler.status(id).stage == .partial)
    var silent = partial
    silent.message = nil
    try library.persist(silent)
    let version = try #require(partial.version)
    let midi = try library.midi(version)
    #expect(midi.starts(with: Data("MThd".utf8)))
    #expect(throws: Error.self) { try library.audio(version) }

    // A later revision cannot redirect repair, retry, or a compatible hit.
    let newer = Version(clip: clip, result: identifier())
    try library.publish(Transcript(version: newer, engine: "second", created: Date(),
                                   notes: [], midiSHA256: nil), midi: Media.midi([]))
    try directory(samples)
    try FileManager.default.copyItem(at: source, to: samples.appending(path: "60.mp3"))
    let repaired = try await terminal(scheduler, scheduler.retry(id))
    #expect(repaired.version == version && repaired.reused && repaired.stage == .done)
    #expect(try library.midi(version) == midi)
    let audio = try library.audio(version)
    try FileManager.default.removeItem(at: audio.piano)
    var orphan = repaired
    orphan.stage = .rendering
    try library.persist(orphan)
    #expect(try await scheduler.recover() == [orphan.id])
    let resumed = try await terminal(scheduler, orphan.id)
    #expect(resumed.version == version && resumed.stage == .done)
    _ = try library.audio(version)
    let hit = try await terminal(scheduler, scheduler.submit(clip))
    #expect(hit.version == version && hit.reused)
    #expect(try library.history(clip).count == 2)
    #expect(engine.calls.withLock { $0 } == 1)
}

@Test func refreshDoesNotJoinAnAlreadyPublishedOrphan() async throws {
    let root = URL.temporaryDirectory.appending(path: identifier())
    defer { try? FileManager.default.removeItem(at: root) }
    let runtime = Runtime(checkout: checkout, ffmpeg: URL(filePath: ProcessInfo.processInfo.environment["AFTERKEY_FFMPEG"] ?? "/opt/homebrew/bin/ffmpeg"))
    let library = try runtime.open(root)
    let clip = try library.ingest(runtime.samples.appending(path: "60.mp3")).id
    try FileManager.default.removeItem(at: library.folder(clip).appending(path: "versions"))
    #expect(try library.summaries(clip).isEmpty)
    let orphan = JobSnapshot(id: identifier(), clip: clip, engine: "test", created: Date(), stage: .transcribing)
    try library.persist(orphan)
    let saved = Version(clip: clip, result: orphan.id)
    let midi = try Media.midi([])
    try library.publish(Transcript(version: saved, engine: "test", created: Date(), notes: [],
                                   midiSHA256: checksum(midi)), midi: midi)
    let engine = CountingEngine()
    let scheduler = try Scheduler(library: library, engine: engine, revision: "test")
    let fresh = try await terminal(scheduler, scheduler.submit(clip, refresh: true))
    #expect(fresh.stage == .done && fresh.version != saved)
    let recovered = try await terminal(scheduler, scheduler.repair(saved))
    #expect(recovered.id == orphan.id && recovered.version == saved)
    #expect(engine.calls.withLock { $0 } == 1)
    var invalid = orphan
    invalid.version = Version(clip: identifier(), result: orphan.id)
    try library.persist(invalid)
    #expect(throws: LibraryError.self) { try library.job(orphan.id) }
}
