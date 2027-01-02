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

// Use only the disposable two-AAC fixture in Launch.md. This runs both models.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERKEY_RELEASE_FIXTURE"] != nil))
func releaseConversion() async throws {
    let root = URL(filePath: try #require(ProcessInfo.processInfo.environment["AFTERKEY_RELEASE_FIXTURE"]))
    let store = root.appending(path: "store")
    try #require(!FileManager.default.fileExists(atPath: store.appending(path: "afterkey-v1").path))
    let pending = Pending(store: store)
    let exports = MIDIExport(store: store)
    let copy = root.appending(path: "Copy/Renamed.m4a")

    // Limit the first client's lifetime, including its library writer lease.
    func convert() async throws -> Recent {
        let client = Client(store: store, runtime: testRuntime)
        try await client.verify()
        let queue = JobQueue(service: client, pending: pending)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(board.writeObjects([root.appending(path: "A/Study.m4a") as NSURL]))
        queue.start()
        queue.enqueue(AudioDropView.files(board))
        for _ in 0..<600 where queue.busy && queue.items.first?.clipID == nil {
            try await Task.sleep(for: .milliseconds(100))
        }
        let clip = try #require(queue.items.first?.clipID)
        queue.enqueue([copy, root.appending(path: "Bad.m4a"), root.appending(path: "B/Study.m4a")])
        queue.closed()
        await queue.finish()
        #expect(queue.items.map(\.name) == ["Bad.m4a"])
        try #require(queue.recents.count == 2)
        let study = try #require(queue.recents.first { $0.id == clip })
        let delivery = Delivery(client: client, exports: exports)
        for row in queue.recents {
            let result = try #require(row.kasper)
            #expect(result.noteCount == (row.id == clip ? 41 : 20))
            let file = try await delivery.prepare(row)
            let saved = root.appending(path: "\(row.id).mid")
            try await exports.save(file) { _ in saved }
            let expected = try Data(contentsOf: saved)
            #expect(expected.starts(with: Data("MThd".utf8)))
            #expect(try Data(contentsOf: file.url) == expected)
            #expect(try await client.midi(clip: row.id, result: result.id) == expected)
        }
        return study
    }
    let study = try await convert()
    let clip = study.id
    let result = try #require(study.kasper)
    let next = Client(store: store, runtime: testRuntime)
    try await pending.begin(clip) // Interrupted after publication, before marker removal.
    let reopened = JobQueue(service: next, pending: pending)
    reopened.start()
    reopened.enqueue([copy])
    await reopened.finish()
    #expect(reopened.items.isEmpty && reopened.reusedID == clip)
    #expect(reopened.recents.count == 2)
    #expect(reopened.recents.first { $0.id == clip }?.kasper?.id == result.id)
    #expect(try await pending.load().isEmpty)
    let bytes = try Data(contentsOf: root.appending(path: "\(clip).mid"))
    let redelivered = try await Delivery(client: next, exports: exports).prepare(study)
    #expect(try Data(contentsOf: redelivered.url) == bytes)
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
    let delivery = Delivery(client: Client(store: store), exports: MIDIExport(store: store))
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
