import Foundation
import Testing
@testable import AfterkeyKit

@Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERKEY_SCALE"] == "1"))
func historicalJobs() async throws {
    let root = URL.temporaryDirectory.appending(path: identifier())
    defer { try? FileManager.default.removeItem(at: root) }
    let runtime = Runtime(checkout: root, ffmpeg: root)
    let library = try runtime.open(root)
    let clip = identifier()
    try directory(library.folder(clip).appending(path: "versions"))
    try save(Recording(id: clip, name: "test", duration: 1, created: Date()),
             to: library.folder(clip).appending(path: "recording.json"))
    for index in 1...5000 {
        try library.persist(JobSnapshot(id: identifier(), clip: clip, engine: "test",
                                        created: Date(), stage: .failed))
        guard [100, 1000, 5000].contains(index) else { continue }
        let scheduler = try runtime.scheduler(for: library)
        let clock = ContinuousClock()
        var samples = [Duration]()
        for _ in 0..<11 {
            let start = clock.now
            let id = try await scheduler.submit(clip)
            samples.append(start.duration(to: clock.now))
            while try await !scheduler.status(id).stage.terminal {
                try await Task.sleep(for: .milliseconds(2))
            }
        }
        print("jobs", index, "first", samples[0], "warm median", samples.dropFirst().sorted()[5])
    }
}
