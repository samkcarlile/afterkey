import AfterkeyKit
import AppKit
import Foundation
import Testing
@testable import Afterkey

struct MIDIExportTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var exporter: MIDIExport { MIDIExport(store: root.appending(path: "store")) }
    // Empty format-0 track.
    private let midi = Data([77, 84, 104, 100, 0, 0, 0, 6, 0, 0, 0, 1, 3, 232,
                             77, 84, 114, 107, 0, 0, 0, 4, 0, 255, 47, 0])

    private func prepare(_ clip: String = "a", _ result: String = "1", _ name: String = "Idea.m4a") async throws -> PreparedMIDI {
        try await exporter.prepare(clipID: clip, resultID: result, name: name, data: midi)
    }

    @Test func stableNamesAndExactCopies() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        async let first = prepare()
        async let second = prepare()
        let (a, b) = try await (first.url, second.url)
        #expect(a == b)
        #expect(a.lastPathComponent.hasPrefix("Idea - "))
        #expect(a.pathExtension == "mid")
        #expect(try Data(contentsOf: a) == midi)
        #expect(try await prepare("b").url.lastPathComponent != a.lastPathComponent)
        #expect(try await prepare("a", "2").url.lastPathComponent != a.lastPathComponent)
        try FileManager.default.removeItem(at: a)
        #expect(try await prepare().url == a)
        try Data([1]).write(to: a)
        let next = try await prepare().url
        #expect(next.lastPathComponent.hasSuffix(" (2).mid"))
        #expect(try Data(contentsOf: a) == Data([1]))
        #expect(try Data(contentsOf: next) == midi)
    }

    @Test func opaqueKeysAndUnsafeNames() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let name = "../:\n" + String(repeating: "🎹", count: 200) + ".wav"
        let url = try await prepare("../a", "../2", name).url
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "exports")
        #expect(url.lastPathComponent.hasPrefix("🎹"))
        #expect(url.lastPathComponent.utf8.count < 255)
        #expect(try await prepare("c", "4", "...").url.lastPathComponent.hasPrefix("Recording"))
    }

    @Test func protectCanonicalAndSaveOriginalBytes() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try await prepare()
        let url = file.url
        let canonical = exporter.store.appending(path: "clips/a/results/1/notes.mid")
        try FileManager.default.createDirectory(at: canonical.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let original = Data([2])
        try original.write(to: canonical)
        await #expect(throws: LibraryError.self) { try await exporter.save(file) { _ in canonical } }
        #expect(try Data(contentsOf: canonical) == original)
        let destination = root.appending(path: "Saved.mid")
        try original.write(to: destination)
        try await exporter.save(file) { name in
            #expect(name == url.lastPathComponent)
            return nil
        }
        #expect(try Data(contentsOf: destination) == original)
        try await exporter.save(file) { _ in
            try? original.write(to: url)
            return destination
        }
        #expect(try Data(contentsOf: destination) == midi)
        try midi.dropLast().write(to: url)
        await #expect(throws: LibraryError.self) {
            try await exporter.prepare(clipID: "a", resultID: "1", name: "Idea", data: midi.dropLast())
        }
        try FileManager.default.removeItem(at: url)
        try await exporter.save(file) { _ in destination }
        #expect(try Data(contentsOf: destination) == midi)
    }

    @MainActor @Test func changedCopyIsPreservedAcrossDragAndSave() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let file = try await prepare()
        var edit = midi
        edit[13] = 100
        try edit.write(to: file.url)
        let handle = MIDIHandle(frame: .zero)
        handle.file = file
        let replacement = try #require(handle.draggingItem()?.item as? NSURL) as URL
        #expect(replacement != file.url)
        #expect(try Data(contentsOf: replacement) == midi)
        let destination = root.appending(path: "Saved.mid")
        try await exporter.save(file) { _ in destination }
        #expect(try Data(contentsOf: destination) == midi)
        #expect(try Data(contentsOf: file.url) == edit)
        try FileManager.default.removeItem(at: file.url)
        try FileManager.default.createSymbolicLink(at: file.url, withDestinationURL: destination)
        let fromLink = try #require(handle.draggingItem()?.item as? NSURL) as URL
        #expect(fromLink == replacement)
        #expect(try Data(contentsOf: fromLink) == midi)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: file.url.path) == destination.path)
        try FileManager.default.removeItem(at: file.url)
        try Data().write(to: file.url)
        let fromEmpty = try #require(handle.draggingItem()?.item as? NSURL) as URL
        #expect(fromEmpty == replacement)
        #expect(try Data(contentsOf: fromEmpty) == midi)
        #expect(try Data(contentsOf: file.url).isEmpty)
    }
}
