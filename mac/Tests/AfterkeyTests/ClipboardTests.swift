import AfterkeyKit
import AppKit
import Testing
import UniformTypeIdentifiers
@testable import Afterkey

@MainActor @Test
func pasteRetainsSnapshotForRetryAfterClipboardCleared() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let wave = NSPasteboard.PasteboardType(UTType.wav.identifier)
    let store = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let ffmpeg = store.appending(path: "ffmpeg")
    let runtime = Runtime(models: store, bridge: store, ffmpeg: ffmpeg, samples: testRuntime.samples)
    let client = try queueClient(store, runtime: runtime)
    let queue = JobQueue(client: client)
    try #require(board.setData(Data(), forType: wave))
    queue.paste(board)
    #expect(queue.pasteError != nil && queue.items.isEmpty)
    board.clearContents()
    let bytes = try Data(contentsOf: testRuntime.samples.appending(path: "60.mp3"))
    try #require(board.setData(bytes, forType: wave))
    queue.paste(board)
    board.clearContents()
    #expect(queue.pasteError == nil)
    #expect(queue.items.map(\.name) == ["Pasted audio.wav"])
    let deadline = ContinuousClock.now + .seconds(5)
    while queue.busy {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(5))
    }
    let failed = try #require(queue.items.first)
    #expect(failed.failure != nil)
    try FileManager.default.createSymbolicLink(at: ffmpeg, withDestinationURL: testRuntime.ffmpeg)
    queue.retry(failed)
    await queue.finish()
    let row = try #require(queue.recents.first)
    #expect(row.name == "Pasted audio.wav")
    #expect(try Data(contentsOf: store.appending(path: "recordings/\(row.id)/source")) == bytes)
}

@MainActor @Test
func pasteFiltersFilesAndStartsTranscription() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let files = ["First.m4a", "Text.txt", "Second.wav"].map { directory.appending(path: $0) }
    for (index, url) in files.enumerated() {
        try FileManager.default.copyItem(at: testRuntime.samples.appending(path: "\(60 + 3 * index).mp3"), to: url)
    }
    let client = try queueClient(directory.appending(path: "store"))
    let queue = JobQueue(client: client)
    board.setString(files[0].path, forType: .string)
    queue.paste(board)
    #expect(queue.pasteError != nil)
    #expect(!queue.busy)
    board.clearContents()
    try #require(board.writeObjects(files.map { $0 as NSURL }))
    queue.paste(board)
    queue.paste(board)
    #expect(queue.pasteError == nil)
    #expect(queue.items.map(\.name) == ["First.m4a", "Second.wav"])
    await queue.finish()
    #expect(queue.recents.map(\.name) == ["Second.wav", "First.m4a"])
    #expect(queue.items.isEmpty)
    #expect(!queue.refreshing)
    for url in files { #expect(FileManager.default.fileExists(atPath: url.path)) }
    queue.paste(board)
    #expect(queue.items.isEmpty)
}

@MainActor @Test
func pasteImportsOnlyOneRepresentationPerItem() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
    try FileManager.default.copyItem(at: testRuntime.samples.appending(path: "60.mp3"), to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let both = NSPasteboardItem()
    let embedded = NSPasteboardItem()
    let wave = NSPasteboard.PasteboardType(UTType.wav.identifier)
    try #require(both.setString(file.absoluteString, forType: .fileURL))
    try #require(both.setData(Data([2]), forType: wave))
    let bytes = try Data(contentsOf: testRuntime.samples.appending(path: "63.mp3"))
    try #require(embedded.setData(bytes, forType: wave))
    try #require(embedded.setData(Data([4]), forType: .init(UTType.mp3.identifier)))
    try #require(board.writeObjects([both, embedded]))
    let store = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let queue = JobQueue(client: try queueClient(store))
    queue.paste(board)
    await queue.finish()
    #expect(queue.recents.map(\.name) == ["Pasted audio.wav", file.lastPathComponent])
    #expect(queue.items.isEmpty)
}
