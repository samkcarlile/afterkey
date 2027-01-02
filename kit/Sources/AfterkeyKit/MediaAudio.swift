import Accelerate
import AVFoundation

extension Media {
    /// Two sequential passes bound working memory even on complete takes.
    /// The first measures, the second writes PCM at one gain for the whole take.
    static func levelMatch(frames: Int, to destination: URL,
                           fill: (Int, AVAudioPCMBuffer) throws -> Void) throws {
        let hop = rate / 10
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(rate)),
              let pcm = buffer.floatChannelData?[0] else { throw LibraryError("No audio buffer available.") }

        func pass(_ use: (Int) throws -> Void) throws {
            for offset in stride(from: 0, to: frames, by: rate) {
                try Task.checkCancellation()
                let n = min(frames - offset, rate)
                buffer.frameLength = UInt32(n)
                try fill(offset, buffer)
                try use(n)
            }
        }

        // Equivalent to lab/listening.py at 44.1 kHz. K-weighting uses a
        // 1.5 kHz +4 dB high shelf followed by a 38 Hz high-pass.
        let coefficients = [
            1.5309095946396625, -2.651169032402396, 1.1691668584809876, -1.663750110244495, 0.7126575309627482,
            0.994607809439911, -1.989215618879822, 0.994607809439911, -1.9892010416922554, 0.9892301960673886,
        ]
        guard let filter = vDSP_biquad_CreateSetupD(coefficients, 2) else {
            throw LibraryError("Could not initialize the loudness meter.")
        }
        defer { vDSP_biquad_DestroySetupD(filter) }
        var delay = [Double](repeating: 0, count: 6)
        var work = [Double](repeating: 0, count: rate)
        var peak: Float = 0
        var energies = [Double]()
        try pass { count in
            var local: Float = 0
            vDSP_maxmgv(pcm, 1, &local, UInt(count))
            peak = max(peak, local)
            let n = max(count, frames < rate / 2 ? rate / 2 : 0)
            work.withUnsafeMutableBufferPointer { data in
                let p = data.baseAddress!
                vDSP_vspdp(pcm, 1, p, 1, UInt(count))
                if n > count { vDSP_vclrD(p + count, 1, UInt(n - count)) }
                vDSP_biquadD(filter, &delay, p, 1, p, 1, UInt(n))
                for offset in stride(from: 0, to: n, by: hop) where n - offset >= hop / 2 {
                    var sum = 0.0
                    vDSP_svesqD(p + offset, 1, &sum, UInt(min(n - offset, hop)))
                    energies.append(sum / Double(hop * 4))
                }
            }
        }
        // 400 ms windows, 75% overlap, absolute gate then relative gate.
        let absolute = pow(10, (-70 + 0.691) / 10)
        let audible = energies.indices.dropFirst(3).map { i in
            energies[i-3...i].reduce(0, +)
        }.filter { $0 >= absolute }
        var gain: Float = 1
        if !audible.isEmpty {
            let relative = audible.reduce(0, +) / Double(audible.count) / 10
            let gated = audible.filter { $0 > relative }
            let loudness = -0.691 + 10 * log10(gated.reduce(0, +) / Double(gated.count))
            gain = Float(pow(10, (-24 - loudness) / 20))
        }
        if peak > 0 { gain = min(gain, 0.97 / peak) }
        let settings = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: Double(rate),
                                     channels: 1, interleaved: true)!.settings
        let output = try AVAudioFile(forWriting: destination, settings: settings)
        defer { output.close() }
        try pass { count in
            vDSP_vsmul(pcm, 1, &gain, pcm, 1, UInt(count))
            try output.write(from: buffer)
        }
    }

    private static let release = (0..<(rate * 16 / 100)).map {
        exp(-7 * Float($0) / Float(rate * 16 / 100))
    }

    /// Match the sparse sample spacing, attack trim, tuning, velocity curve
    /// and exponential release from lab/audio.py.
    private func sample(_ pitch: Int, in directory: URL) throws -> [Float] {
        let key = ((pitch + 1) / 3) * 3
        // AVFoundation can open MP3 headers but fail to decode in headless
        // sessions. Decode each root once, with the same offline FFmpeg.
        let url = directory.appending(path: "\(key).wav")
        if !FileManager.default.fileExists(atPath: url.path) {
            do { _ = try convert(samples.appending(path: "\(key).mp3"), to: url) }
            catch is CancellationError { throw CancellationError() }
            catch { throw LibraryError("Cannot decode piano sample \(key).mp3. Check FFmpeg and the Salamander bank.") }
        }
        guard let source = try? AVAudioFile(forReading: url), source.length > 0,
              source.length <= Self.rate * 60,
              let buffer = AVAudioPCMBuffer(pcmFormat: source.processingFormat,
                                             frameCapacity: UInt32(source.length)),
              let channels = buffer.floatChannelData else {
            throw LibraryError("Piano sample \(key).mp3 missing or invalid. Check the Salamander bank.")
        }
        try source.read(into: buffer)
        let count = Int(buffer.frameLength)
        guard count > 0 else { throw LibraryError("Empty piano sample.") }
        let x = channels[0]
        var peak: Float = 0
        vDSP_maxmgv(x, 1, &peak, UInt(count))
        guard let attack = (0..<count).first(where: { abs(x[$0]) > peak * 0.02 }) else {
            throw LibraryError("Silent piano sample.")
        }
        let sr = buffer.format.sampleRate
        var start = Float(max(0, attack - Int(sr * 0.002)))
        var step = Float(sr / Double(Self.rate) * pow(2, Double(pitch - key) / 12))
        let length = Int((Float(count - 1) - start) / step)
        guard length > 0 else { throw LibraryError("Truncated piano sample.") }
        var ramp = [Float](repeating: 0, count: length)
        var voice = [Float](repeating: 0, count: length)
        vDSP_vramp(&start, &step, &ramp, 1, UInt(length))
        vDSP_vlint(x, ramp, 1, &voice, 1, UInt(length), UInt(count))
        return voice
    }

    private struct Voice {
        let sample: [Float]
        let onset, release, end: Int
        let gain: Float

        func mix(into output: UnsafeMutablePointer<Float>, block: Range<Int>, scratch: UnsafeMutablePointer<Float>) {
            let start = max(block.lowerBound, onset)
            let stop = min(block.upperBound, end)
            let length = UInt(stop - start)
            let target = output + (start - block.lowerBound)
            var velocity = gain
            sample.withUnsafeBufferPointer { data in
                vDSP_vsmul(data.baseAddress! + (start - onset), 1, &velocity, scratch, 1, length)
            }
            if stop > release {
                let tail = scratch + max(release - start, 0)
                Media.release.withUnsafeBufferPointer { fade in
                    vDSP_vmul(tail, 1, fade.baseAddress! + max(start - release, 0), 1,
                              tail, 1, UInt(stop - max(start, release)))
                }
            }
            vDSP_vadd(scratch, 1, target, 1, target, 1, length)
        }
    }

    public func render(_ notes: [PianoNote], duration: Double, to destination: URL) throws {
        let sr = Double(Self.rate)
        guard duration >= 0.5 / sr, duration * sr <= Double(UInt32.max) else {
            throw LibraryError("Invalid playback duration.")
        }
        let frames = Int((duration * sr).rounded())
        let directory = destination.deletingLastPathComponent().appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        var bank = [Int: [Float]]()
        var voices = [Voice]()
        for note in notes {
            try Task.checkCancellation()
            try Self.validate(note)
            let onset = Int((note.start * sr).rounded(.toNearestOrEven))
            guard onset < frames else { continue }
            guard (21...108).contains(note.pitch) else { throw LibraryError("Note outside piano range.") }
            let release = max(onset + 1, Int((note.end * sr).rounded(.toNearestOrEven)))
            let audio = try bank[note.pitch] ?? sample(note.pitch, in: directory)
            bank[note.pitch] = audio
            voices.append(Voice(sample: audio, onset: onset, release: release,
                                end: min(onset + audio.count, release + Self.release.count),
                                gain: pow(Float(note.velocity) / 100, 1.35)))
        }
        voices.sort { $0.onset < $1.onset }
        var next = 0
        var active = [Voice]()
        var scratch = [Float](repeating: 0, count: Self.rate)
        try Self.levelMatch(frames: frames, to: destination) { offset, buffer in
            if offset == 0 { next = 0; active.removeAll() }
            let block = offset..<(offset + Int(buffer.frameLength))
            let output = buffer.floatChannelData![0]
            vDSP_vclr(output, 1, UInt(block.count))
            active.removeAll { $0.end <= offset }
            while next < voices.count, voices[next].onset < block.upperBound {
                active.append(voices[next])
                next += 1
            }
            for voice in active { voice.mix(into: output, block: block, scratch: &scratch) }
        }
    }
}
