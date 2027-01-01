import Foundation
import Testing
@testable import Keyframe

// Driven by mac/performance. Never select the default library or port.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KEYFRAME_PERF"] != nil))
func syntheticPerformance() async throws {
    let root = URL(filePath: try #require(ProcessInfo.processInfo.environment["KEYFRAME_PERF"]))
    let store = root.appending(path: "native")
    let client = Client(store: store, port: 28746)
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

private struct NoImport: RecordingService {
    func recents() -> [Recent] { [] }
    func upload(_ url: URL) throws -> String { throw CancellationError() }
    func submit(_ clip: String) throws -> String { throw CancellationError() }
    func progress(_ job: String) throws -> Job { throw CancellationError() }
}

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KEYFRAME_LONG_PERF"] != nil))
func longPlaybackPerformance() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["KEYFRAME_LONG_PERF"])
    let client = Client(store: URL(filePath: path), port: 28746)
    let row = try #require(try await client.recents().first)
    let take = try #require(Take(row))
    for _ in 0..<3 {
        let start = ContinuousClock.now
        let (_, player) = try await client.audition(take, offline: true)
        print("PERF open", take.duration, start.duration(to: .now))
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
