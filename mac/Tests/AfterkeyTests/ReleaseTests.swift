import AppKit
import Testing
@testable import Afterkey

private actor RecoveryService: RecordingService {
    var submissions: [String] = []
    func recents() -> [Recent] {
        [Recent(id: "published", name: "Study", duration: 6,
                results: ["kasper": RecordingResult(id: "result", noteCount: 2, audioAvailable: true, currentDefault: true)]),
         Recent(id: "earlier", name: "Study", duration: 6,
                results: ["kasper": RecordingResult(id: "saved", noteCount: 2, audioAvailable: true, currentDefault: false)])]
    }
    func upload(_ url: URL) -> String { "new" }
    func submit(_ clip: String) -> String {
        submissions.append(clip)
        return clip
    }
    func progress(_ job: String) -> Job {
        Job(status: .done, stage: "done", message: "", results: ["kasper": "result"])
    }
}

@MainActor @Test
func recoverOnlyUnpublishedClipsAndFinishQueuedDrops() async throws {
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let pending = Pending(store: store)
    try #require(try await pending.load().isEmpty)
    try await pending.begin("published")
    try await pending.begin("interrupted")
    await #expect(throws: ServiceError.self) { try await pending.begin("../unsafe") }
    let service = RecoveryService()
    let queue = JobQueue(service: service, pending: Pending(store: store))
    queue.start()
    queue.enqueue([URL(filePath: "/Study.m4a")])
    await queue.finish()
    queue.enqueue([URL(filePath: "/Later.m4a")])
    #expect(queue.items.isEmpty && !queue.busy)
    #expect(await service.submissions == ["interrupted", "new"])
    #expect(try await pending.load().isEmpty)
}

// Use only the disposable two-AAC fixture in Launch.md. This starts real workers.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERKEY_RELEASE_FIXTURE"] != nil))
func releaseConversion() async throws {
    let root = URL(filePath: try #require(ProcessInfo.processInfo.environment["AFTERKEY_RELEASE_FIXTURE"]))
    let store = root.appending(path: "store")
    let checkout = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let files = FileManager.default
    try #require(!files.fileExists(atPath: store.appending(path: "collection_id").path))
    try #require(!files.fileExists(atPath: store.appending(path: "clips").path))
    for path in ["A/expected.mid", "B/expected.mid", "link"] {
        try #require(!files.fileExists(atPath: root.appending(path: path).path))
    }
    let first = ServiceController(checkout: checkout, store: store)
    let client = Client(store: store, port: 18746, controller: first)
    let pending = Pending(store: store)
    let queue = JobQueue(service: client, pending: pending)
    let exports = MIDIExport(store: store)
    let copy = root.appending(path: "Copy/Renamed.m4a")
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    try #require(board.writeObjects([root.appending(path: "A/Study.m4a") as NSURL]))
    queue.start()
    queue.enqueue(AudioDropView.files(board))
    for _ in 0..<600 where queue.busy && queue.items.first?.stage != "Processing" {
        try await Task.sleep(for: .milliseconds(100))
    }
    try #require(queue.items.first?.stage == "Processing")
    let clip = try #require(queue.items.first?.clipID)
    #expect(try await pending.load() == [clip])
    queue.enqueue([copy, root.appending(path: "Bad.m4a"), root.appending(path: "B/Study.m4a")])
    queue.closed()
    await queue.finish()
    #expect(queue.items.map(\.name) == ["Bad.m4a"])
    try #require(queue.recents.count == 2)
    let study = try #require(queue.recents.first { $0.id == clip })
    let result = try #require(study.kasper)
    #expect(result.noteCount == 41)
    #expect(queue.recents.first { $0.id != clip }?.kasper?.noteCount == 20)
    let delivery = Delivery(client: client, exports: exports)
    for row in queue.recents {
        let file = try await delivery.prepare(row)
        let saved = root.appending(path: row.id == clip ? "A/expected.mid" : "B/expected.mid")
        try await exports.save(file) { _ in saved }
        #expect(try Data(contentsOf: saved) == Data(contentsOf: file.url))
    }
    let raw = store.appending(path: "cache/\(result.id)/raw.json")
    let stamp = try #require(try raw.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
    await first.shutdown()

    let second = ServiceController(checkout: checkout, store: store)
    let next = Client(store: store, port: 18746, controller: second)
    let reopened = JobQueue(service: next, pending: pending)
    try await pending.begin(clip) // Interrupted after publication, before marker removal.
    reopened.start()
    reopened.enqueue([copy])
    await reopened.finish()
    #expect(reopened.items.isEmpty && reopened.reusedID == clip)
    #expect(reopened.recents.count == 2 && reopened.recents.first?.kasper?.id == result.id)
    #expect(try await pending.load().isEmpty)
    #expect(try raw.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == stamp)
    let bytes = try await next.midi(clip: clip, result: result.id)
    #expect(try bytes == Data(contentsOf: root.appending(path: "A/expected.mid")))
    let unavailable = ServiceController(checkout: root, store: store)
    await #expect(throws: ServiceError.self) { try await unavailable.workbench(clip: clip) }
    await unavailable.shutdown()
    let redelivered = try await Delivery(client: next, exports: exports).prepare(study)
    #expect(try Data(contentsOf: redelivered.url) == bytes)
    let link = try await second.workbench(clip: clip)
    #expect(link.absoluteString == "http://127.0.0.1:5173/?clip=\(clip)")
    try link.absoluteString.write(to: root.appending(path: "link"), atomically: true, encoding: .utf8)
    // Optional bounded inspection window for a named local browser session.
    for _ in 0..<600 where files.fileExists(atPath: root.appending(path: "inspect").path) {
        try await Task.sleep(for: .milliseconds(250))
    }
    await second.shutdown()
}

@MainActor @Test
func brokenPublishedMarkerDoesNotBlockOtherRecovery() async throws {
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    try FileManager.default.createDirectory(at: store.appending(path: "afterkey-pending/published"),
                                            withIntermediateDirectories: true)
    let pending = Pending(store: store)
    try await pending.begin("waiting")
    let service = RecoveryService()
    let queue = JobQueue(service: service, pending: pending)
    queue.start()
    await queue.finish()
    #expect(await service.submissions == ["waiting"])
    #expect(try await pending.load() == ["published"])
    #expect(queue.items.first?.failure != nil)
}

@MainActor @Test
func earlierResultIsPlayableButDoesNotCompletePendingDefaultRun() async throws {
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let pending = Pending(store: store)
    try await pending.begin("earlier")
    let service = RecoveryService()
    let queue = JobQueue(service: service, pending: pending)
    queue.start()
    await queue.finish()
    #expect(await service.submissions == ["earlier"])
    #expect(try await pending.load().isEmpty)
    let saved = try #require(queue.recents.first { $0.id == "earlier" })
    #expect(Take(saved)?.result == "saved")
    let delivery = Delivery(client: Client(store: store, port: 18746), exports: MIDIExport(store: store))
    #expect(delivery.selected(in: [saved])?.kasper?.id == "saved")
}

@Test func upgradeRecoversUnfinishedMarkersOnce() async throws {
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let old = store.appending(path: "keyframe-pending")
    try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
    try Data().write(to: old.appending(path: "first"))
    let pending = Pending(store: store)
    #expect(try await pending.load() == ["first"])
    try await pending.begin("first")
    try await pending.begin("next")
    #expect(try await pending.load() == ["first", "next"])
    try await pending.finish("first")
    #expect(try await pending.load() == ["next"])
}
