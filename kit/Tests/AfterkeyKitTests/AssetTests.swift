import Foundation
import Testing
@testable import AfterkeyKit

@Test func restoresDerivedFilesAndPreservesVersion() throws {
    let root = URL.temporaryDirectory.appending(path: identifier())
    defer { try? FileManager.default.removeItem(at: root) }
    let media = Media(ffmpeg: URL(filePath: ProcessInfo.processInfo.environment["AFTERKEY_FFMPEG"] ?? "/opt/homebrew/bin/ffmpeg"),
                      samples: root)
    let library = try Library(root: root, media: media)
    let source = root.appending(path: "test.wav")
    try media.render([], duration: 1, to: source)
    let row = try library.ingest(source)
    let folder = try library.folder(row.id)
    let input = folder.appending(path: "input.wav")
    let listening = folder.appending(path: "original.wav")
    let bytes = try Data(contentsOf: input)
    try FileManager.default.removeItem(at: input)
    try Data("broken".utf8).write(to: listening)
    #expect(try library.ingest(source).id == row.id)
    #expect(try Data(contentsOf: input) == bytes)
    let version = Version(clip: row.id, result: identifier())
    let midi = try Media.midi([])
    let result = Transcript(version: version, engine: "test", created: Date(), notes: [],
                            midiSHA256: checksum(midi))
    try library.publish(result, midi: midi)
    #expect(!library.audioAvailable(version))
    let path = try library.destination(version)
    let metadata = path.appending(path: "result.json")
    let originalResult = try Data(contentsOf: metadata)
    let notes = path.appending(path: "notes.mid")
    try FileManager.default.removeItem(at: notes)
    try library.repair(version)
    #expect(try Data(contentsOf: notes) == midi)
    #expect(library.audioAvailable(version))
    let piano = try library.audio(version).piano

    // Same-size PCM damage must not reach inference or playback.
    for wav in [input, listening, piano] {
        var damaged = try Data(contentsOf: wav)
        damaged[damaged.count - 128] ^= 0x7f
        try damaged.write(to: wav)
    }
    #expect(throws: LibraryError.self) { try library.audio(version) }
    try library.repair(version)
    #expect(try Data(contentsOf: input) == bytes)
    #expect(try library.audio(version).piano == piano)
    #expect(try Data(contentsOf: metadata) == originalResult)

    let stored = folder.appending(path: "source")
    try Data("damaged".utf8).write(to: stored)
    try FileManager.default.removeItem(at: input)
    #expect(throws: LibraryError.self) { try library.canonical(row) }
    try FileManager.default.removeItem(at: piano)
    #expect(throws: LibraryError.self) { try library.repair(version) }
    // The missing input is reported, but both listening tracks are available.
    _ = try library.audio(version)
    #expect(try library.midi(version) == midi)
    #expect(try library.ingest(source).id == row.id)
    #expect(try digest(stored) == row.id)
    #expect(try Data(contentsOf: metadata) == originalResult)
    #expect(try library.summaries(row.id).map(\.version) == [version])
    try Data("bad cache".utf8).write(to: path.appending(path: "summary.json"))
    #expect(try library.summaries(row.id).first?.noteCount == 0)
    try Data("damaged".utf8).write(to: metadata)
    #expect(try library.summaries(row.id).isEmpty)
    #expect(throws: Error.self) { try library.repair(version) }
    #expect(try Data(contentsOf: notes) == midi)
}

@Test func rebuildsRecentForLegacyLibraries() throws {
    let root = URL.temporaryDirectory.appending(path: identifier())
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root, media: Media(ffmpeg: root, samples: root))
    var ids: [String] = []
    for index in 0..<12 {
        let row = Recording(id: identifier(), name: "legacy", duration: 1,
                            created: Date(timeIntervalSince1970: Double(index)))
        try directory(library.folder(row.id))
        try save(row, to: library.folder(row.id).appending(path: "recording.json"))
        ids.insert(row.id, at: 0)
    }
    #expect(try library.recent().map(\.id) == Array(ids.prefix(10)))
    try Data("bad cache".utf8).write(to: root.appending(path: "recent.json"))
    #expect(try library.recent(limit: 2).map(\.id) == Array(ids.prefix(2)))
    #expect(try library.recent(limit: 12).map(\.id) == ids)
    try FileManager.default.removeItem(at: library.folder(ids[0]))
    #expect(try library.recent().map(\.id) == Array(ids[1...10]))
}

@Test func midiRecoveryRespectsOriginalBytes() async throws {
    let root = URL.temporaryDirectory.appending(path: identifier())
    defer { try? FileManager.default.removeItem(at: root) }
    let library = try Library(root: root, media: Media(ffmpeg: root, samples: root))
    let version = Version(clip: identifier(), result: identifier())
    let notes = [PianoNote(pitch: 60, start: 0, end: 1, velocity: 80)]
    let original = try Media.midi(notes)
    let legacy = Transcript(version: version, engine: "old", created: Date(), notes: [], midiSHA256: nil)
    try library.publish(legacy, midi: original)
    let path = try library.destination(version).appending(path: "notes.mid")
    try save(Recording(id: version.clip, name: "fixture", duration: 1, created: Date()),
             to: library.folder(version.clip).appending(path: "recording.json"))
    #expect(throws: LibraryError.self) { try library.midi(version) }
    #expect(throws: LibraryError.self) { try library.midi(version, selection: 0..<0.5) }
    #expect(throws: LibraryError.self) { try library.repair(version) }
    let interrupted = JobSnapshot(id: identifier(), clip: version.clip, engine: "old",
                                  created: Date(), stage: .rendering, version: version)
    try library.persist(interrupted)
    let scheduler = try Runtime(checkout: root, ffmpeg: root).scheduler(for: library)
    #expect(try await scheduler.recover() == [interrupted.id])
    for await _ in try await scheduler.updates(interrupted.id) {}
    #expect(try library.job(interrupted.id).stage == .failed)
    #expect(try Data(contentsOf: path) == original)
    let mismatch = Transcript(version: version, engine: "old", created: Date(), notes: [],
                              midiSHA256: checksum(original))
    #expect(try library.midi(mismatch) == original)
    try FileManager.default.removeItem(at: path)
    #expect(throws: LibraryError.self) { try library.midi(mismatch, restoring: true) }
    #expect(!FileManager.default.fileExists(atPath: path.path))
    // Missing legacy MIDI is recoverable. Matching legacy bytes remain usable.
    let empty = try Media.midi([])
    #expect(try library.midi(version) == empty)
    #expect(try library.midi(legacy, restoring: true) == empty)
    #expect(try library.midi(version, selection: 0..<0.5) == empty)
    #expect(try Data(contentsOf: path) == empty)
}
