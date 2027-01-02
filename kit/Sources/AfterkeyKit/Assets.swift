import AVFoundation
import CryptoKit
import Foundation

private var files: FileManager { .default }

func digest(_ url: URL) throws -> String {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    var hash = SHA256()
    while let block = try file.read(upToCount: 1024 * 1024) {
        try Task.checkCancellation()
        hash.update(data: block)
    }
    return hash.finalize().map { String(format: "%02x", $0) }.joined()
}

extension Library {
    /// Publish only the durable result and its MIDI. Playback can be regenerated later.
    func publish(_ transcript: Transcript, midi: Data) throws {
        let temp = try stage()
        defer { try? files.removeItem(at: temp) }
        try midi.write(to: temp.appending(path: "notes.mid"))
        try save(transcript, to: temp.appending(path: "result.json"))
        try Task.checkCancellation()
        let target = try destination(transcript.version)
        try directory(target.deletingLastPathComponent())
        try files.moveItem(at: temp, to: target)
    }

    // Legacy WAVs have no digest. Validate PCM format and frame count in either case.
    private func valid(_ wav: URL, _ row: Recording, verifyDigest: Bool = true) -> Bool {
        guard let audio = try? AVAudioFile(forReading: wav),
              audio.fileFormat.commonFormat == .pcmFormatInt16,
              audio.fileFormat.channelCount == 1, audio.fileFormat.sampleRate == Double(Media.rate),
              audio.length == Int64((row.duration * Double(Media.rate)).rounded()) else { return false }
        guard verifyDigest else { return true }
        let sidecar = wav.appendingPathExtension("sha256")
        guard files.fileExists(atPath: sidecar.path) else { return true }
        guard let expected = try? String(contentsOf: sidecar, encoding: .utf8) else { return false }
        return (try? digest(wav)) == expected
    }

    func stamp(_ wav: URL) throws {
        try digest(wav).write(to: wav.appendingPathExtension("sha256"), atomically: true, encoding: .utf8)
    }

    /// Same-volume atomic replacement preserves the old file until publication.
    func install(_ staged: URL, at destination: URL) throws {
        guard rename(staged.path, destination.path) == 0 else {
            throw LibraryError("Could not restore \(destination.lastPathComponent). Check the library permissions.")
        }
    }

    private func replace(_ wav: URL, with staged: URL) throws {
        try stamp(staged)
        try Task.checkCancellation()
        try install(staged, at: wav)
        try install(staged.appendingPathExtension("sha256"), at: wav.appendingPathExtension("sha256"))
    }

    func canonical(_ row: Recording) throws -> URL {
        let base = try folder(row.id)
        let input = base.appending(path: "input.wav")
        if !valid(input, row) {
            let source = base.appending(path: "source")
            guard (try? digest(source)) == row.id else {
                try Task.checkCancellation()
                throw LibraryError("Original bytes missing or damaged. Reimport the original recording.")
            }
            let temp = try stage()
            defer { try? files.removeItem(at: temp) }
            let wav = temp.appending(path: "input.wav")
            guard try media.convert(source, to: wav) == row.duration else {
                throw LibraryError("Restored audio has a different duration. Check FFmpeg.")
            }
            try replace(input, with: wav)
        }
        return input
    }

    func restoreListening(_ row: Recording, input: URL) throws {
        let original = try folder(row.id).appending(path: "original.wav")
        if !valid(original, row) {
            let temp = try stage()
            defer { try? files.removeItem(at: temp) }
            let wav = temp.appending(path: "original.wav")
            try Media.listen(AVAudioFile(forReading: input), to: wav)
            try replace(original, with: wav)
        }
    }

    func repair(_ version: Version) throws {
        let row = try recording(version.clip)
        let result = try transcript(version)
        _ = try midi(result, restoring: true)
        // Neither audio track depends on the other. Restore both when possible.
        let original = Result { try restoreListening(row, input: canonical(row)) }
        try Task.checkCancellation()
        let piano = try destination(version).appending(path: "piano.wav")
        if !valid(piano, row) {
            let temp = try stage()
            defer { try? files.removeItem(at: temp) }
            let wav = temp.appending(path: "piano.wav")
            try media.render(result.notes, duration: row.duration, to: wav)
            try replace(piano, with: wav)
        }
        try original.get()
    }

    /// Lightweight availability for Recent. Verify full checksums on playback/repair.
    public func audioAvailable(_ version: Version) -> Bool {
        (try? audio(version, verifyDigest: false)) != nil
    }

    public func audio(_ version: Version) throws -> (original: URL, piano: URL) {
        try audio(version, verifyDigest: true)
    }

    private func audio(_ version: Version, verifyDigest: Bool) throws -> (original: URL, piano: URL) {
        let row = try recording(version.clip)
        let original = try folder(version.clip).appending(path: "original.wav")
        let piano = try destination(version).appending(path: "piano.wav")
        guard valid(original, row, verifyDigest: verifyDigest), valid(piano, row, verifyDigest: verifyDigest) else {
            throw LibraryError("Audio unavailable. Retry playback rendering.")
        }
        return (original, piano)
    }
}
