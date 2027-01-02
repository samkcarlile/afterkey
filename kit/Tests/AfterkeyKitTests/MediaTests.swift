import AVFoundation
import XCTest
@testable import AfterkeyKit

final class MediaTests: XCTestCase {
    private let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)

    override func setUpWithError() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try FileManager.default.removeItem(at: folder)
    }

    func testSelectionClipsSustainsAndOrdersReattacks() throws {
        let notes = [
            PianoNote(pitch: 60, start: 1.5, end: 3, velocity: 80),
            PianoNote(pitch: 60, start: 0, end: 1.5, velocity: 10),
            PianoNote(pitch: 65, start: 0, end: 1, velocity: 99),
            PianoNote(pitch: 66, start: 2, end: 4, velocity: 99),
        ]
        let bytes = try Media.midi(notes, selection: 1..<2)
        XCTAssertEqual(Array(bytes.prefix(14)), Array("MThd".utf8) + [0,0,0,6,0,0,0,1,3,232])
        XCTAssertEqual(Array(bytes.dropFirst(14).prefix(8)), Array("MTrk".utf8) + [0,0,0,22])
        XCTAssertEqual(Array(bytes.dropFirst(22)), [
            0, 0x90, 60, 10, 0x87, 0x68, 0x80, 60, 0,
            0, 0x90, 60, 80, 0x87, 0x68, 0x80, 60, 0,
            0, 0xff, 0x2f, 0,
        ])
    }

    func testMinimumTicksAndInvalidValues() throws {
        let short = PianoNote(pitch: 70, start: 0, end: 0.0001, velocity: 0)
        XCTAssertEqual(Array(try Media.midi([short]).dropFirst(22).prefix(8)),
                       [0, 0x90, 70, 1, 1, 0x80, 70, 0])
        XCTAssertThrowsError(try Media.midi([short], selection: 0..<0))
        XCTAssertThrowsError(try Media.midi([PianoNote(pitch: 60, start: 1, end: .nan, velocity: 1)]))
        XCTAssertThrowsError(try Media.midi([PianoNote(pitch: 60, start: 1, end: 2, velocity: 128)]))
    }

    private func samples(_ url: URL) throws -> [Float] {
        let audio = try AVAudioFile(forReading: url)
        XCTAssertEqual(audio.fileFormat.sampleRate, 44100)
        XCTAssertEqual(audio.fileFormat.channelCount, 1)
        XCTAssertEqual(audio.fileFormat.commonFormat, .pcmFormatInt16)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: audio.processingFormat,
                                                    frameCapacity: UInt32(audio.length)))
        try audio.read(into: buffer)
        return Array(UnsafeBufferPointer(start: buffer.floatChannelData![0], count: Int(buffer.frameLength)))
    }

    func testShortSilenceAndInvalidDuration() throws {
        let media = Media(ffmpeg: folder, samples: folder)
        let output = folder.appending(path: "silence.wav")
        XCTAssertThrowsError(try media.render([], duration: .infinity, to: output))
        try media.render([], duration: 0.1, to: output)
        let data = try samples(output)
        XCTAssertEqual(data.count, 4410)
        XCTAssertTrue(data.allSatisfy { $0 == 0 })
    }

    func testListeningCopyAndSparseSampleRender() throws {
        guard let path = ProcessInfo.processInfo.environment["AFTERKEY_FFMPEG"], !path.isEmpty else {
            throw XCTSkip("Run ./afterkey test with FFmpeg installed.")
        }
        let media = Media(ffmpeg: URL(fileURLWithPath: path), samples: folder)
        // Synthetic 1 kHz tone in a WAV container. FFmpeg probes bytes, so
        // no MP3 encoder, external samples, or private recordings are required.
        let source = folder.appending(path: "tone.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let output = try AVAudioFile(forWriting: source, settings: format.settings)
        let tone = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 88200)!
        tone.frameLength = tone.frameCapacity
        for i in 0..<88200 { tone.floatChannelData![0][i] = Float(0.5 * sin(Double(i) * 2000 * .pi / 44100)) }
        try output.write(from: tone)
        output.close()
        let canonical = folder.appending(path: "input.wav")
        let listening = folder.appending(path: "original.wav")
        let duration = try media.convert(source, to: canonical, start: 0.25, end: 1.5, listening: listening)
        XCTAssertEqual(duration, 1.25, accuracy: 1e-6)
        XCTAssertEqual(try XCTUnwrap(samples(canonical).max()), 0.5, accuracy: 0.001)
        let original = try samples(listening)
        XCTAssertEqual(original.count, 55125)
        XCTAssertEqual(try XCTUnwrap(original.max()), 0.089, accuracy: 0.002)
        let piano = folder.appending(path: "piano.wav")
        let note = PianoNote(pitch: 61, start: 0.8, end: 0.98, velocity: 80)
        XCTAssertThrowsError(try media.render([note], duration: duration, to: piano))
        try FileManager.default.copyItem(at: source, to: folder.appending(path: "60.mp3"))
        try media.render([note], duration: duration, to: piano)
        let data = try samples(piano)
        XCTAssertEqual(data.count, original.count)
        XCTAssertTrue(data.prefix(35280).allSatisfy { $0 == 0 })
        XCTAssertGreaterThan(try XCTUnwrap(data[35280..<43218].max()), 0.05)
        XCTAssertGreaterThan(try XCTUnwrap(data[44100..<45000].max()), 0.01)
        XCTAssertTrue(data.suffix(4410).allSatisfy { $0 == 0 })
    }
}
