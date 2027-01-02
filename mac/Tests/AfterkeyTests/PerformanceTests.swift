import CryptoKit
import Foundation
import Testing
@testable import Afterkey

// Driven by mac/performance. Never select the default library.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERKEY_PERF"] != nil))
func syntheticPerformance() async throws {
    let root = URL(filePath: try #require(ProcessInfo.processInfo.environment["AFTERKEY_PERF"]))
    let store = root.appending(path: "native")
    let client = Client(store: store, runtime: testRuntime)
    try await client.verify()
    let delivery = Delivery(client: client, exports: MIDIExport(store: store))
    for files in [[49], [49], [49], [5, 24, 40]] {
        let queue = JobQueue(service: client, pending: Pending(store: store))
        let urls = files.map { root.appending(path: "\($0).m4a") }
        let start = ContinuousClock.now
        queue.enqueue(urls)
        let first = try #require(queue.items.first)
        while queue.busy && !queue.recents.contains(where: { $0.id == first.clipID && $0.kasper != nil }) {
            try await Task.sleep(for: .milliseconds(5))
        }
        let row = try #require(queue.recents.first { $0.id == first.clipID })
        _ = try await delivery.prepare(row)
        let ready = start.duration(to: .now)
        await queue.finish()
        print("PERF", files, "first MIDI", ready, "complete", start.duration(to: .now), "reuse", queue.reusedID != nil)
        try #require(queue.items.isEmpty)
        if files.count > 1 {
            for _ in 0..<3 {
                let t = ContinuousClock.now
                _ = try await delivery.prepare(row)
                let mid = ContinuousClock.now
                let (_, player) = try await client.audition(try #require(Take(row)), offline: true)
                print("PERF MIDI", t.duration(to: mid), "audio", mid.duration(to: .now))
                player.stop()
            }
        }
    }
    for row in try await client.recents() {
        let result = try #require(row.kasper)
        let bytes = try await client.midi(clip: row.id, result: result.id)
        print("PERF", row.name, result.noteCount, "notes", bytes.count, "MIDI bytes", SHA256.hash(data: bytes))
    }
    // Measure only synchronous enqueue. The stub never opens a file.
    for n in [100, 500, 1000, 2000] {
        let queue = JobQueue(service: NoImport())
        let urls = (0..<n).map { root.appending(path: "\($0).test") }
        let start = ContinuousClock.now
        queue.enqueue(urls)
        print("PERF enqueue", n, start.duration(to: .now))
        try #require(queue.items.count == n)
        await queue.finish()
    }
}

// Generate metadata only in a separate scratch library. Measure the actual
// ten-row query, without paying for thousands of unrelated audio imports.
@Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERKEY_LONG_PERF"] != nil))
func recentPerformance() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["AFTERKEY_LONG_PERF"])
    let store = URL(filePath: path).appending(path: "recent-\(UUID())")
    let client = Client(store: store, runtime: testRuntime)
    try await client.verify()
    for i in 1...2000 {
        let id = String(format: "%064d", i)
        let folder = store.appending(path: "recordings/\(id)")
        try FileManager.default.createDirectory(at: folder.appending(path: "versions"), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: [
            "id": id, "name": "Study", "duration": 6, "created": i
        ])
        try data.write(to: folder.appending(path: "recording.json"))
        if [100, 500, 1000, 2000].contains(i) {
            var times: [Duration] = []
            for _ in 0..<7 {
                let start = ContinuousClock.now
                let rows = try await client.recents()
                times.append(start.duration(to: .now))
                #expect(rows.count == 10 && rows.first?.id == id)
            }
            print("PERF Recent", i, "median", times.sorted()[3])
        }
    }
}

private struct NoImport: RecordingService {
    func recents() -> [Recent] { [] }
    func upload(_ url: URL) throws -> String { throw CancellationError() }
    func submit(_ clip: String) throws -> String { throw CancellationError() }
    func progress(_ job: String) throws -> Job { throw CancellationError() }
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERKEY_LONG_PERF"] != nil))
func longPlaybackPerformance() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["AFTERKEY_LONG_PERF"])
    let root = URL(filePath: path)
    let store = root.appending(path: "long-import")
    let client = Client(store: store, runtime: testRuntime)
    for minutes in [1, 5, 10] {
        let start = ContinuousClock.now
        let id = try await client.upload(root.appending(path: "\(minutes)-min.m4a"))
        print("PERF import", minutes, "min", start.duration(to: .now))
        #expect(try await client.recents().first?.id == id)
    }
    let row = try #require(try await client.recents().first)
    let original = store.appending(path: "recordings/\(row.id)/original.wav")
    try #require(row.duration > 590)
    for _ in 0..<3 {
        let start = ContinuousClock.now
        let player = try await Playback(original: original, midi: original, offline: true)
        print("PERF open", row.duration, start.duration(to: .now))
        try player.play()
        let playing = ContinuousClock.now
        for i in 0..<100 {
            if i.isMultiple(of: 20) { player.selectMIDI(i.isMultiple(of: 40)) }
            _ = try player.render(frames: 4096)
        }
        print("PERF render 409600 frames", playing.duration(to: .now))
        player.stop()
    }
}
