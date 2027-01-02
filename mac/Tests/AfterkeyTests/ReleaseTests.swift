import AfterkeyKit
import AppKit
import Testing
@testable import Afterkey

// Use only the disposable two-AAC fixture in Launch.md. This runs both models.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERKEY_RELEASE_FIXTURE"] != nil))
func releaseConversion() async throws {
    let root = URL(filePath: try #require(ProcessInfo.processInfo.environment["AFTERKEY_RELEASE_FIXTURE"]))
    let store = root.appending(path: "store")
    try #require(!FileManager.default.fileExists(atPath: store.appending(path: "afterkey-v1").path))
    let exports = MIDIExport(store: store)
    let copy = root.appending(path: "Copy/Renamed.m4a")

    // Limit the first client's lifetime, including its library writer lease.
    weak var writer: Scheduler?
    func convert() async throws -> Recent {
        let client = Client(store: store, runtime: testRuntime)
        try await client.verify()
        writer = try await client.writer()
        let queue = JobQueue(client: client)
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
            let result = try #require(row.result)
            #expect(result.noteCount == (row.id == clip ? 41 : 20))
            let file = try await delivery.prepare(row)
            let saved = root.appending(path: "\(row.id).mid")
            try await exports.save(file) { _ in saved }
            let expected = try Data(contentsOf: saved)
            #expect(expected.starts(with: Data("MThd".utf8)))
            #expect(try Data(contentsOf: file.url) == expected)
            #expect(try await client.midi(Version(clip: row.id, result: result.id)) == expected)
        }
        return study
    }
    let study = try await convert()
    // Terminal updates can precede the end of asynchronous engine cleanup.
    for _ in 0..<100 where writer != nil { try await Task.sleep(for: .milliseconds(50)) }
    try #require(writer == nil)
    let clip = study.id
    let result = try #require(study.result)
    let next = Client(store: store, runtime: testRuntime)
    let marker = store.appending(path: "afterkey-pending/\(clip)")
    try FileManager.default.createDirectory(at: marker.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data().write(to: marker) // Legacy interruption after publication.
    let reopened = JobQueue(client: next)
    reopened.start()
    reopened.enqueue([copy])
    await reopened.finish()
    try #require(reopened.error == nil)
    #expect(reopened.items.compactMap(\.failure).isEmpty)
    #expect(reopened.items.isEmpty && reopened.reusedID == clip)
    #expect(reopened.recents.count == 2)
    #expect(reopened.recents.first { $0.id == clip }?.result?.id == result.id)
    #expect(!FileManager.default.fileExists(atPath: marker.path))
    let bytes = try Data(contentsOf: root.appending(path: "\(clip).mid"))
    let redelivered = try await Delivery(client: next, exports: exports).prepare(study)
    #expect(try Data(contentsOf: redelivered.url) == bytes)
}
