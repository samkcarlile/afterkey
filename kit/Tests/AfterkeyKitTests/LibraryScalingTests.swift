import Foundation
import XCTest
@testable import AfterkeyKit

final class LibraryScalingTests: XCTestCase {
    func testLibraryScaling() throws {
        guard ProcessInfo.processInfo.environment["AFTERKEY_SCALE"] == "1" else {
            throw XCTSkip("AFTERKEY_SCALE=1 ./afterkey test --filter LibraryScalingTests")
        }
        let root = URL.temporaryDirectory.appending(path: identifier())
        defer { try? FileManager.default.removeItem(at: root) }
        let library = try Library(root: root, media: Media(ffmpeg: root, samples: root))
        let notes = (0..<2000).map { i in
            PianoNote(pitch: 60, start: Double(i), end: Double(i) + 0.2, velocity: 60)
        }
        let midi = try Media.midi(notes)
        let clip = identifier()
        for index in 0..<1000 {
            let row = Recording(id: index == 999 ? clip : identifier(), name: "synthetic",
                                duration: 2000, created: Date())
            let folder = try library.folder(row.id)
            try directory(folder.appending(path: "versions"))
            try save(row, to: folder.appending(path: "recording.json"))
        }
        for _ in 0..<50 {
            let version = Version(clip: clip, result: identifier())
            let result = Transcript(version: version, engine: "test", created: Date(),
                                    notes: notes, midiSHA256: checksum(midi))
            try directory(library.destination(version))
            try save(result, to: library.destination(version).appending(path: "result.json"))
        }
        func measureRead(_ name: String, _ read: () throws -> Int) throws {
            let durations = try (0..<6).map { _ in
                try ContinuousClock().measure { _ = try read() }
            }
            print("\(name): first \(durations[0]), median warm \(durations.dropFirst().sorted()[2])")
        }
        try measureRead("Recent 10/1000") { try library.recent().count }
        try measureRead("History 50 × 2000") { try library.summaries(clip).count }
    }
}
