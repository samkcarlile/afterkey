import AppKit
import Testing
@testable import Keyframe

@MainActor @Test
func keyboardSelectionFollowsClipInsteadOfPositionOrName() {
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let delivery = Delivery(client: Client(store: store, port: 18746), exports: MIDIExport(store: store))
    let result = RecordingResult(id: "shared", noteCount: 0, audioAvailable: false)
    let a = Recent(id: "a", name: "Study", duration: 6, results: ["kasper": result])
    let b = Recent(id: "b", name: "Study", duration: 6, results: ["kasper": result])
    let other = Recent(id: "c", name: "Study", duration: 6, results: ["transkun": result])
    let rows = [a, other, b]
    #expect(delivery.selected(in: rows)?.id == a.id)
    delivery.moveSelection(by: 1, in: rows)
    #expect(delivery.selected(in: [b, a])?.id == b.id)
    #expect(delivery.selected(in: [a, other]) == nil)
    delivery.moveSelection(by: -1, in: rows)
    #expect(delivery.selected(in: rows)?.id == a.id)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KEYFRAME_DELIVERY_FIXTURE"] != nil))
func syntheticAPIToDragPasteboard() async throws {
    let fixture = try #require(ProcessInfo.processInfo.environment["KEYFRAME_DELIVERY_FIXTURE"])
    let root = URL(filePath: fixture, directoryHint: .isDirectory)
    let store = root.appending(path: "store")
    let client = Client(store: store, port: 18746)
    // Edit and delete only the copies produced by this test, even on a reused fixture.
    let scratch = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let delivery = Delivery(client: client, exports: MIDIExport(store: scratch))
    let rows = try await client.recents()
    try #require(rows.count == 2 && rows.allSatisfy { $0.name == "Study.m4a" })
    var names = Set<String>()
    for row in rows {
        let result = try #require(row.kasper)
        let expected = try Data(contentsOf: root.appending(path: result.noteCount == 41 ? "A/expected.mid" : "B/expected.mid"))
        let url = try await delivery.prepare(row)
        let handle = MIDIHandle(frame: .zero)
        handle.file = url
        let writer = try #require(handle.draggingItem()?.item as? NSURL)
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        try #require(board.writeObjects([writer]))
        let received = try #require((board.readObjects(forClasses: [NSURL.self]) as? [URL])?.first)
        #expect(try Data(contentsOf: received) == expected)
        #expect(try await delivery.prepare(row).url == received)
        let missing = Recent(id: row.id, name: row.name, duration: row.duration, results: [
            "kasper": RecordingResult(id: "missing", noteCount: 1, audioAvailable: false)
        ])
        await #expect(throws: ServiceError.self) { try await delivery.prepare(missing) }
        let edited = Data("External edit".utf8)
        try edited.write(to: received, options: .atomic)
        let replacement = try await delivery.prepare(row)
        #expect(try Data(contentsOf: received) == edited)
        #expect(try Data(contentsOf: replacement.url) == expected)
        try FileManager.default.removeItem(at: replacement.url)
        let restored = try await delivery.prepare(row)
        #expect(try Data(contentsOf: restored.url) == expected)
        names.insert(received.lastPathComponent)
    }
    #expect(names.count == 2)
}
