import AppKit
import Testing
@testable import Afterkey

@MainActor @Test
func acceptsTemporaryAudioURLsButNotPromises() throws {
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: directory) }
    let audio = directory.appending(path: "Test.m4a")
    let text = directory.appending(path: "Test.txt")
    try Data().write(to: audio)
    try Data().write(to: text)
    try #require(board.writeObjects([audio as NSURL, text as NSURL]))
    #expect(AudioDropView.files(board).map(\.lastPathComponent) == ["Test.m4a"])
    board.clearContents()
    board.setString("public.mpeg-4-audio", forType: .init("com.apple.pasteboard.promised-file-content-type"))
    #expect(AudioDropView.files(board).isEmpty)
}
