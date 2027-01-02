import AfterkeyKit
import AppKit
import Synchronization
import Testing
@testable import Afterkey

@MainActor @Test
func keyboardSelectionFollowsClipInsteadOfPositionOrName() {
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let delivery = Delivery(client: Client(store: store), exports: MIDIExport(store: store))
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

private final class TwoResults: TranscriptionEngine {
    let pitch = Mutex(60)
    func transcribe(_ wav: URL, progress: @Sendable (Double) -> Void) throws -> [PianoNote] {
        let value = pitch.withLock { current in
            defer { current += 3 }
            return current
        }
        return [PianoNote(pitch: value, start: 0, end: 0.2, velocity: 85)]
    }
}

@MainActor @Test
func explicitSelectionKeepsTheAuditionedResultWhenANewerVersionFinishes() async throws {
    let store = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let library = try testRuntime.open(store)
    let client = Client(store: store, runtime: testRuntime)
    let delivery = Delivery(client: client, exports: MIDIExport(store: store))
    let clip = try await client.upload(testRuntime.samples.appending(path: "60.mp3"))
    let scheduler = try Scheduler(library: library, engine: TwoResults(), revision: "test")
    func next() async throws -> Recent {
        let id = try await scheduler.submit(clip, refresh: true)
        for _ in 0..<250 {
            if try await scheduler.status(id).stage.terminal { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        try #require(try await scheduler.status(id).stage == .done)
        return try #require(try await client.recents().first)
    }

    let a = try await next()
    delivery.select(a)
    let expected = try await delivery.prepare(a)
    let (notes, player) = try await client.audition(try #require(Take(a)), offline: true)
    defer { player.stop() }
    try player.play()
    let b = try await next()
    _ = try player.render(frames: 4096)
    #expect(player.isPlaying && notes.first?.pitch == 60)
    let selected = try #require(delivery.selected(in: [b]))
    #expect(selected.kasper?.id == a.kasper?.id)
    #expect(try await delivery.prepare(selected).data == expected.data)
    #expect(delivery.selected(in: []) == nil)
    delivery.select(b)
    #expect(try await delivery.prepare(b).data != expected.data)
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERKEY_DELIVERY_FIXTURE"] != nil))
func syntheticNativeToDragPasteboard() async throws {
    let fixture = try #require(ProcessInfo.processInfo.environment["AFTERKEY_DELIVERY_FIXTURE"])
    let root = URL(filePath: fixture, directoryHint: .isDirectory)
    let store = root.appending(path: "store")
    let client = Client(store: store)
    // Edit and delete only the copies produced by this test, even on a reused fixture.
    let scratch = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let delivery = Delivery(client: client, exports: MIDIExport(store: scratch))
    let rows = try await client.recents()
    try #require(rows.count == 2 && rows.allSatisfy { $0.name == "Study.m4a" })
    var names = Set<String>()
    for row in rows {
        try #require(row.kasper != nil)
        let expected = try Data(contentsOf: root.appending(path: "\(row.id).mid"))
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
        await #expect(throws: Error.self) { try await delivery.prepare(missing) }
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
