import AVFoundation
import Foundation

public struct Media: Sendable {
    let ffmpeg, samples: URL
    static let rate = 44_100

    /// samples points directly to the Salamander directory of sparse MP3s.
    public init(ffmpeg: URL, samples: URL) {
        self.ffmpeg = ffmpeg
        self.samples = samples
    }

    /// Decode into a new file. Keep inference PCM separate from the optional
    /// level-matched listening copy so audition gain never changes inference.
    public func convert(_ source: URL, to destination: URL, start: Double = 0,
                        end: Double? = nil, listening: URL? = nil) throws -> Double {
        guard start.isFinite, start >= 0, end.map({ $0.isFinite && $0 > start }) ?? true else {
            throw LibraryError("Choose a nonempty audio range starting at or after zero.")
        }
        try Task.checkCancellation()
        let process = Process()
        process.executableURL = ffmpeg
        var args = ["-nostdin", "-protocol_whitelist", "file", "-loglevel", "error",
                    "-n", "-i", source.path, "-ss", String(start)]
        if let end { args += ["-t", String(end - start)] }
        process.arguments = args + ["-map", "0:a:0", "-ar", String(Self.rate),
                                    "-ac", "1", "-c:a", "pcm_s16le", "-f", "wav", destination.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() }
        catch { throw LibraryError("Could not start FFmpeg. Check the audio tools installation.") }
        while process.isRunning {
            if Task.isCancelled {
                process.terminate()
                process.waitUntilExit()
                throw CancellationError()
            }
            Thread.sleep(forTimeInterval: 0.02)
        }
        try Task.checkCancellation()
        guard process.terminationStatus == 0,
              let input = try? AVAudioFile(forReading: destination), input.length > 0 else {
            throw LibraryError("FFmpeg could not import audio. Check the file, selected range and destination.")
        }
        let frames = Int(input.length)
        if let listening { try Self.listen(input, to: listening) }
        return Double(frames) / Double(Self.rate)
    }

    static func listen(_ input: AVAudioFile, to destination: URL) throws {
        try levelMatch(frames: Int(input.length), to: destination) { offset, buffer in
            if offset == 0 { input.framePosition = 0 }
            let count = buffer.frameLength
            try input.read(into: buffer, frameCount: count)
            guard buffer.frameLength == count else { throw LibraryError("Incomplete audio read.") }
        }
    }

    static func validate(_ note: PianoNote) throws {
        guard (0...127).contains(note.pitch), (0...127).contains(note.velocity),
              note.start >= 0, note.end > note.start, note.end.isFinite,
              note.end <= Double(UInt32.max) else {
            throw LibraryError("Invalid note pitch, velocity or time.")
        }
    }

    /// SMF format 0 at the default 120 bpm, 1000 ticks per beat. A selection
    /// includes sounding notes at its left edge and clips tails at its right.
    public static func midi(_ notes: [PianoNote], selection: Range<Double>? = nil) throws -> Data {
        let start = selection?.lowerBound ?? 0
        let end = selection?.upperBound ?? Double.greatestFiniteMagnitude
        guard start >= 0, end.isFinite, end > start else {
            throw LibraryError("Choose a nonempty MIDI range starting at or after zero.")
        }
        var events = [(Int, Int, Int)]()
        for note in notes {
            try validate(note)
            guard note.start < end, note.end > start else { continue }
            let on = Int((max(0, note.start - start) * 2000).rounded(.toNearestOrEven))
            let off = Int(((min(note.end, end) - start) * 2000).rounded(.toNearestOrEven))
            events.append((on, note.pitch, max(1, note.velocity)))
            events.append((max(on + 1, off), note.pitch, 0))
        }

        // Sort note-off before note-on on reattacks at the same tick.
        events.sort(by: <)
        var track = Data()
        var previous = 0
        var status: UInt8 = 0
        for (tick, pitch, velocity) in events {
            let delta = tick - previous
            guard delta <= 0x0fff_ffff else { throw LibraryError("MIDI event gap too long.") }
            for shift in [21, 14, 7] where delta >> shift > 0 {
                track.append(UInt8((delta >> shift) & 127) | 0x80)
            }
            track.append(UInt8(delta & 127))
            let message: UInt8 = velocity == 0 ? 0x80 : 0x90
            if status != message {
                track.append(message)
                status = message
            }
            track.append(UInt8(pitch))
            track.append(UInt8(velocity))
            previous = tick
        }
        track += [0, 0xff, 0x2f, 0]
        guard let length = UInt32(exactly: track.count) else { throw LibraryError("MIDI track too long.") }
        var file = Data("MThd".utf8)
        file += [0, 0, 0, 6, 0, 0, 0, 1, 0x03, 0xe8]
        file += Data("MTrk".utf8)
        withUnsafeBytes(of: length.bigEndian) { file.append(contentsOf: $0) }
        file.append(track)
        return file
    }
}
