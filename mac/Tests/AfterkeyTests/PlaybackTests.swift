import AVFoundation
import Testing
@testable import Afterkey

private let sampleRate = 44_100.0
private let period = 4096
private let durationFrames = period * 128

// Opposite baseline signs expose gain ramps. Offset attacks expose routing and drift.
private func wav(_ url: URL, midi: Bool) throws {
    let format = try #require(AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 1))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: UInt32(period)))
    buffer.frameLength = UInt32(period)
    let samples = try #require(buffer.floatChannelData?[0])
    samples.initialize(repeating: midi ? -0.125 : 0.125, count: period)
    samples[midi ? 3072 : 2048] = midi ? -0.875 : 0.875
    let file = try AVAudioFile(forWriting: url, settings: format.settings)
    for _ in 0..<(durationFrames / period) { try file.write(from: buffer) }
}

@MainActor
private func offlinePair() async throws -> Playback {
    let dir = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = dir.appending(path: "a.wav")
    let b = dir.appending(path: "b.wav")
    try wav(a, midi: false)
    try wav(b, midi: true)
    return try await Playback(original: a, midi: b, offline: true)
}

@MainActor
private func samples(_ player: Playback, count: Int) throws -> [Float] {
    var output: [Float] = []
    while output.count < count {
        let buffer = try player.render(frames: UInt32(min(256, count - output.count)))
        let data = try #require(buffer.floatChannelData?[0])
        output.append(contentsOf: UnsafeBufferPointer(start: data, count: Int(buffer.frameLength)))
    }
    return output
}

@MainActor @Test
func offlineGainRampRoutingAndClock() async throws {
    let player = try await offlinePair()
    defer { player.stop() }
    #expect(!player.isPlaying)
    try player.play()
    var errors = [Int]()
    for i in 0..<128 {
        let midi = !i.isMultiple(of: 2)
        player.selectMIDI(midi)
        let block = try samples(player, count: period)
        let sign: Float = midi ? -1 : 1
        if i > 0 {
            #expect(block[0] * sign < -0.05)
            #expect(block.prefix(1536).contains { abs($0) < 0.02 })
        }
        #expect(block[1536...].allSatisfy { $0 * sign > 0.05 })
        let attacks = block.indices.filter { abs(block[$0]) > 0.4 }
        try #require(attacks.count == 1)
        errors.append(abs(attacks[0] - (midi ? 3072 : 2048)))
        #expect(abs(player.position * sampleRate - Double((i + 1) * period)) <= 256)
    }
    print("Playback: 128 attacks, max error \(errors.max()!) frames, block 256 at 44100 Hz")
    #expect(errors.max()! <= 256)
    #expect(!player.isPlaying)
    #expect(try samples(player, count: 512).allSatisfy { $0 == 0 })
}

@MainActor @Test
func offlineSeekPauseResumeAndStop() async throws {
    let player = try await offlinePair()
    try player.play()
    for i in [28, 62, 3, 90, 0] {
        let offset = period * i + 101
        try player.seek(to: Double(offset) / sampleRate)
        let block = try samples(player, count: 2560)
        #expect(block.indices.filter { abs(block[$0]) > 0.4 } == [2048 - 101])
        player.pause()
        #expect(abs(player.position * sampleRate - Double(offset + 2560)) < 1)
        #expect(try samples(player, count: 512).allSatisfy { $0 == 0 })
        player.selectMIDI(true)
        try player.play()
        let resumed = try samples(player, count: 4608)
        #expect(resumed[4096 + 3072 - 101 - 2560] < -0.4)
        player.selectMIDI(false)
    }
    try player.seek(to: 1e9)
    #expect(!player.isPlaying)
    try player.play()
    #expect(player.position == 0)
    player.stop()
    #expect(!player.isPlaying)
    #expect(throws: (any Error).self) { try player.play() }
    #expect(throws: (any Error).self) { try player.render(frames: 256) }
}

@MainActor @Test
func outputChangePausesWithoutLosingPosition() async throws {
    let player = try await offlinePair()
    defer { player.stop() }
    try player.play()
    _ = try samples(player, count: 4096)
    let position = player.position
    player.configurationChanged()
    for _ in 0..<100 where player.isPlaying { await Task.yield() }
    #expect(!player.isPlaying)
    #expect(player.position == position)
    try player.play()
    _ = try samples(player, count: 1024)
    #expect(player.position > position)
}
