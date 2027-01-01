import Foundation
import Testing
@testable import Keyframe

struct MIDIExportTests {
    private let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    private var exporter: MIDIExport { MIDIExport(store: root.appending(path: "store")) }
    // Empty format-0 track.
    private let midi = Data([77, 84, 104, 100, 0, 0, 0, 6, 0, 0, 0, 1, 3, 232,
                             77, 84, 114, 107, 0, 0, 0, 4, 0, 255, 47, 0])

    private func prepare(_ clip: String = "a", _ result: String = "1", _ name: String = "Idea.m4a") async throws -> URL {
        try await exporter.prepare(clipID: clip, resultID: result, name: name, data: midi)
    }

    @Test func stableNamesAndExactCopies() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        async let first = prepare()
        async let second = prepare()
        let (a, b) = try await (first, second)
        #expect(a == b)
        #expect(a.lastPathComponent.hasPrefix("Idea - "))
        #expect(a.pathExtension == "mid")
        #expect(try Data(contentsOf: a) == midi)
        #expect(try await prepare("b").lastPathComponent != a.lastPathComponent)
        #expect(try await prepare("a", "2").lastPathComponent != a.lastPathComponent)
        try FileManager.default.removeItem(at: a)
        #expect(try await prepare() == a)
        try Data([1]).write(to: a)
        let next = try await prepare()
        #expect(next.lastPathComponent.hasSuffix(" (2).mid"))
        #expect(try Data(contentsOf: a) == Data([1]))
        #expect(try Data(contentsOf: next) == midi)
    }

    @Test func opaqueKeysAndUnsafeNames() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let name = "../:\n" + String(repeating: "🎹", count: 200) + ".wav"
        let url = try await prepare("../a", "../2", name)
        #expect(url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent == "exports")
        #expect(url.lastPathComponent.hasPrefix("🎹"))
        #expect(url.lastPathComponent.utf8.count < 255)
        #expect(try await prepare("c", "4", "...").lastPathComponent.hasPrefix("Recording"))
    }

    @Test func protectCanonicalAndRejectMissingOrTruncatedSource() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try await prepare()
        let canonical = exporter.store.appending(path: "clips/a/results/1/notes.mid")
        try FileManager.default.createDirectory(at: canonical.deletingLastPathComponent(),
                                                withIntermediateDirectories: true)
        let original = Data([2])
        try original.write(to: canonical)
        await #expect(throws: ServiceError.self) { try await exporter.save(url) { _ in canonical } }
        #expect(try Data(contentsOf: canonical) == original)
        let destination = root.appending(path: "Saved.mid")
        try original.write(to: destination)
        try await exporter.save(url) { name in
            #expect(name == url.lastPathComponent)
            return nil
        }
        #expect(try Data(contentsOf: destination) == original)
        try await exporter.save(url) { _ in
            try? original.write(to: url)
            return destination
        }
        #expect(try Data(contentsOf: destination) == midi)
        try midi.dropLast().write(to: url)
        await #expect(throws: ServiceError.self) { try await exporter.save(url) { _ in destination } }
        try FileManager.default.removeItem(at: url)
        await #expect(throws: Error.self) { try await exporter.save(url) { _ in destination } }
        #expect(try Data(contentsOf: destination) == midi)
    }
}
