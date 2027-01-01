import AppKit
import Testing
@testable import Keyframe

@MainActor @Test
func dragPublishesPersistentFileURLForExternalCopyOnly() throws {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let target = root.appending(path: "Destination")
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }

    // Format 0, one empty track with an end-of-track event.
    let bytes = Data([
        77, 84, 104, 100, 0, 0, 0, 6, 0, 0, 0, 1, 1, 224,
        77, 84, 114, 107, 0, 0, 0, 4, 0, 255, 47, 0
    ])
    let file = root.appending(path: "Take #2 ♫.mid")
    try bytes.write(to: file)
    let board = NSPasteboard.withUniqueName()
    defer { board.releaseGlobally() }
    do {
        let handle = MIDIHandle(frame: .zero)
        handle.url = file
        let item = try #require(handle.draggingItem())
        let writer = try #require(item.item as? NSURL)
        try #require(board.writeObjects([writer]))
    }
    #expect(MIDIHandle.operations(for: .outsideApplication) == .copy)
    #expect(MIDIHandle.operations(for: .withinApplication).isEmpty)
    #expect(board.types?.contains(.fileURL) == true)
    let received = board.readObjects(forClasses: [NSURL.self], options: [
        .urlReadingFileURLsOnly: true
    ]) as? [URL]
    let source = try #require(received?.first)
    #expect(received == [file])
    let copy = target.appending(path: source.lastPathComponent)
    try FileManager.default.copyItem(at: source, to: copy)
    #expect(try Data(contentsOf: copy) == bytes)
    #expect(try Data(contentsOf: file) == bytes)
}

@MainActor @Test
func missingExportPreventsDrag() throws {
    let handle = MIDIHandle(frame: .zero)
    let files = FileManager.default
    let file = files.temporaryDirectory.appending(path: "\(UUID()).mid")
    handle.url = file
    var missing = 0
    handle.onMissing = { missing += 1 }
    #expect(handle.draggingItem() == nil)
    try Data().write(to: file)
    defer { try? files.removeItem(at: file) }
    #expect(handle.draggingItem() == nil)
    try Data([1]).write(to: file)
    let link = files.temporaryDirectory.appending(path: "\(UUID()).mid")
    try files.createSymbolicLink(at: link, withDestinationURL: file)
    defer { try? files.removeItem(at: link) }
    handle.url = link
    #expect(handle.draggingItem() == nil)
    #expect(missing == 3)
}
