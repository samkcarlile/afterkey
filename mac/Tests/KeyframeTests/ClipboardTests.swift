import AppKit
import Testing
import UniformTypeIdentifiers
@testable import Keyframe

private actor ClipboardService: RecordingService {
    private(set) var uploads: [URL] = []
    private(set) var contents: [Data] = []
    private(set) var submissions: [String] = []
    let failFirst: Bool

    init(failFirst: Bool = false) {
        self.failFirst = failFirst
    }

    func recents() -> [Recent] { [] }

    func upload(_ url: URL) throws -> String {
        uploads.append(url)
        contents.append(try Data(contentsOf: url))
        if failFirst && uploads.count == 1 { throw ServiceError(message: "Service unavailable") }
        return url.lastPathComponent
    }

    func submit(_ clip: String) -> String {
        submissions.append(clip)
        return clip
    }

    func progress(_ job: String) -> Job {
        Job(status: .done, stage: "done", message: "", results: ["kasper": "result"])
    }
}

@MainActor @Test
func pasteSnapshotsAudioAndCleansUpAfterFailureAndRetry() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let wave = NSPasteboard.PasteboardType(UTType.wav.identifier)
    let service = ClipboardService(failFirst: true)
    let queue = JobQueue(service: service)
    try #require(board.setData(Data(), forType: wave))
    queue.paste(board)
    #expect(queue.pasteError != nil && queue.items.isEmpty)
    board.clearContents()
    let bytes = Data([82, 73, 70, 70, 38, 0, 0, 0, 87, 65, 86, 69, 102, 109, 116, 32,
                      16, 0, 0, 0, 1, 0, 1, 0, 64, 31, 0, 0, 128, 62, 0, 0, 2, 0, 16, 0,
                      100, 97, 116, 97, 2, 0, 0, 0, 0, 0])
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
    #expect(failed.failure == "Service unavailable")
    let first = try #require(await service.uploads.first)
    #expect(!FileManager.default.fileExists(atPath: first.deletingLastPathComponent().path))
    queue.retry(failed)
    await queue.finish()
    #expect(queue.items.isEmpty)
    #expect(await service.contents == [bytes, bytes])
    #expect(await service.submissions == ["Pasted audio.wav"])
    let last = try #require(await service.uploads.last)
    #expect(!FileManager.default.fileExists(atPath: last.deletingLastPathComponent().path))
}

@MainActor @Test
func pasteFiltersFilesAndStartsTranscription() async throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let files = ["First.m4a", "Text.txt", "Second.wav"].map { directory.appending(path: $0) }
    for url in files { try Data().write(to: url) }
    let service = ClipboardService()
    let queue = JobQueue(service: service)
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
    #expect(await service.submissions == ["First.m4a", "Second.wav"])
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
    try Data([1]).write(to: file)
    defer { try? FileManager.default.removeItem(at: file) }
    let both = NSPasteboardItem()
    let embedded = NSPasteboardItem()
    let wave = NSPasteboard.PasteboardType(UTType.wav.identifier)
    try #require(both.setString(file.absoluteString, forType: .fileURL))
    try #require(both.setData(Data([2]), forType: wave))
    try #require(embedded.setData(Data([3]), forType: wave))
    try #require(embedded.setData(Data([4]), forType: .init(UTType.mp3.identifier)))
    try #require(board.writeObjects([both, embedded]))
    let service = ClipboardService()
    let queue = JobQueue(service: service)
    queue.paste(board)
    await queue.finish()
    #expect(await service.contents == [Data([1]), Data([3])])
}
