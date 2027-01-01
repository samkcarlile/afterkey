import AVFoundation

/// A single pair of level-matched WAVs, streamed by AVFoundation. All transport
/// mutations happen on the main actor. The render thread never calls app code.
@MainActor
final class Playback: NSObject {
    private let engine = AVAudioEngine()
    private let original = AVAudioPlayerNode()
    private let midi = AVAudioPlayerNode()
    private var files: [AVAudioFile]
    private let rate: Double
    private let length: AVAudioFramePosition
    private var startFrame: AVAudioFramePosition = 0
    private var lastFrame: AVAudioFramePosition = 0
    private var running = false

    private enum Failure: LocalizedError {
        case incompatible, unavailable
        var errorDescription: String? {
            switch self {
            case .incompatible: "These audio files can’t be compared."
            case .unavailable: "Audio output unavailable."
            }
        }
    }

    private static nonisolated func open(_ urls: [URL]) async throws -> sending [AVAudioFile] {
        let files = try urls.map { try AVAudioFile(forReading: $0) }
        guard files.allSatisfy({
            $0.length > 0 && $0.length <= UInt32.max
                && $0.processingFormat.channelCount == 1
                && $0.processingFormat.sampleRate == files[0].processingFormat.sampleRate
        }) else { throw Failure.incompatible }
        return files
    }

    init(original: URL, midi: URL, offline: Bool = false) async throws {
        let pair = try await Self.open([original, midi])
        let format = pair[0].processingFormat
        files = pair
        rate = format.sampleRate
        length = pair[0].length
        super.init()
        for node in [self.original, self.midi] {
            engine.attach(node)
            engine.connect(node, to: engine.mainMixerNode, format: format)
        }
        selectMIDI(false)
        if offline {
            try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(configurationChanged),
            name: .AVAudioEngineConfigurationChange, object: engine)
    }

    // Configuration notifications can arrive on an internal audio queue.
    @objc private nonisolated func configurationChanged() {
        Task { @MainActor [weak self] in self?.pause() }
    }

    private func updateClock() {
        guard running else { return }
        guard engine.isRunning else {
            halt()
            return
        }
        if let time = original.lastRenderTime, time.isSampleTimeValid, let elapsed = original.playerTime(forNodeTime: time) {
            lastFrame = min(length, max(lastFrame, startFrame + elapsed.sampleTime))
            if lastFrame == length { halt() }
        }
    }

    var position: Double {
        updateClock()
        return Double(lastFrame) / rate
    }

    var isPlaying: Bool {
        updateClock()
        return running
    }

    func selectMIDI(_ enabled: Bool) {
        // The built-in mixer ramps these two input gains on its render clock.
        original.volume = enabled ? 0 : 1
        midi.volume = enabled ? 1 : 0
    }

    func play() throws {
        guard !isPlaying else { return }
        guard !files.isEmpty else { throw Failure.unavailable }
        if lastFrame == length { lastFrame = 0 }
        startFrame = lastFrame
        if !engine.isRunning { try engine.start() }
        for (node, file) in zip([original, midi], files) {
            let remaining = min(file.length, length) - startFrame
            if remaining > 0 {
                node.scheduleSegment(file, startingFrame: startFrame, frameCount: UInt32(remaining), at: nil)
            }
        }
        // Give both players the same future deadline. In manual mode the clock
        // stands still until the next call to renderOffline.
        let deadline = engine.isInManualRenderingMode ? nil : AVAudioTime(
            hostTime: mach_absolute_time() + AVAudioTime.hostTime(forSeconds: 0.04))
        original.play(at: deadline)
        midi.play(at: deadline)
        running = true
    }

    func seek(to seconds: Double) throws {
        guard seconds.isFinite else { return }
        let resume = isPlaying
        halt()
        lastFrame = Int64(min(Double(length), max(0, seconds * rate)).rounded())
        if resume && lastFrame < length { try play() }
    }

    func pause() {
        updateClock()
        halt()
    }

    private func halt() {
        guard running else { return }
        running = false
        original.stop()
        midi.stop()
        if !engine.isInManualRenderingMode { engine.pause() }
    }

    func stop() {
        NotificationCenter.default.removeObserver(self)
        pause()
        engine.stop()
        files.removeAll()
    }

    /// Offline verification pulls the production graph without an output device.
    func render(frames: AVAudioFrameCount) throws -> AVAudioPCMBuffer {
        guard engine.isInManualRenderingMode, engine.isRunning,
              frames > 0, frames <= engine.manualRenderingMaximumFrameCount,
              let buffer = AVAudioPCMBuffer(pcmFormat: engine.manualRenderingFormat, frameCapacity: frames)
        else { throw Failure.unavailable }
        for _ in 0..<10 {
            switch try engine.renderOffline(frames, to: buffer) {
            case .success: return buffer
            case .cannotDoInCurrentContext: continue
            default: throw Failure.unavailable
            }
        }
        throw Failure.unavailable
    }
}
