import AfterkeyKit
import Foundation
import Testing
@testable import Afterkey

var testRuntime: Runtime {
    let checkout = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    var runtime = Runtime(checkout: checkout, ffmpeg: URL(filePath:
        ProcessInfo.processInfo.environment["AFTERKEY_FFMPEG"] ?? "/opt/homebrew/bin/ffmpeg"))
    if ProcessInfo.processInfo.environment["AFTERKEY_COMPUTE"] == "cpu" { runtime.compute = .cpu }
    return runtime
}

@Test func nativeClientRejectsLegacyCollectionWithoutModification() async throws {
    let store = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
    let marker = store.appending(path: "collection_id")
    let id = Data(UUID().uuidString.utf8)
    try id.write(to: marker)
    let client = Client(store: store)
    await #expect(throws: Error.self) { try await client.recents() }
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.path) == ["collection_id"])
    #expect(try Data(contentsOf: marker) == id)
}

@Test func independentNativeStoresDoNotShareJobsOrResults() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let store = root.appending(path: "first")
    let runtime = Runtime(checkout: root, ffmpeg: root.appending(path: "ffmpeg"))
    let first = Client(store: store, runtime: runtime)
    let second = Client(store: root.appending(path: "second"), runtime: runtime)
    #expect(try await first.recents().isEmpty)
    #expect(try await second.recents().isEmpty)
    let unknown = String(repeating: "a", count: 64)
    await #expect(throws: Error.self) { try await first.submit(unknown) }
    await #expect(throws: Error.self) { try await second.midi(clip: unknown, result: "../invalid") }
    #expect(try runtime.open(store).jobs().isEmpty)
}

@Test func nativeImportIsVisibleThroughKitAndSurvivesMissingEngine() async throws {
    let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    let sample = testRuntime.samples.appending(path: "60.mp3")
    let runtime = Runtime(checkout: root, ffmpeg: testRuntime.ffmpeg)
    let store = root.appending(path: "store")
    let client = Client(store: store, runtime: runtime)
    let clip = try await client.upload(sample)
    #expect(try await client.upload(sample) == clip)
    let library = try runtime.open(store)
    #expect(try library.recordings().map(\.id) == [clip])
    let id = try await client.submit(clip)
    for _ in 0..<100 {
        if try library.job(id).stage.terminal { break }
        try await Task.sleep(for: .milliseconds(20))
    }
    #expect(try library.job(id).stage == .failed)
    let progress = try await client.progress(id)
    #expect(progress.status == .error && !progress.message.isEmpty)
    #expect(try library.history(clip).isEmpty)
    #expect(try await client.recents().first?.id == clip)
}
