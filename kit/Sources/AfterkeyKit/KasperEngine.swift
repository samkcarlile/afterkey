import CoreML
import Foundation
import Synchronization

/// Synchronous inference, called off the main actor by the library queue.
/// Supply a trusted bridge and a directory containing s42 and s137.
public final class KasperEngine: TranscriptionEngine {
    public enum Compute: Sendable { case cpu, automatic }
    public static let revision = "kasper-0.7.0-ensemble-cpu-v1"
    public static let automaticRevision = "kasper-0.7.0-ensemble-auto-v1"
    private let models, bridge: URL
    private let ffmpeg: URL?
    private let compute: Compute
    // Reuse the pair across queued takes. Never retain audio or callbacks.
    private let loaded = Mutex<ModelPair?>(nil)

    public func releaseResources() { loaded.withLock { $0 = nil } }

    public init(models: URL, bridge: URL, ffmpeg: URL? = nil, compute: Compute = .cpu) {
        self.models = models
        self.bridge = bridge
        self.ffmpeg = ffmpeg
        self.compute = compute
    }

    public func transcribe(_ wav: URL, progress: @Sendable (Double) -> Void) throws -> [PianoNote] {
        try Task.checkCancellation()
        guard let handle = dlopen(bridge.path, RTLD_NOW | RTLD_LOCAL) else {
            let detail = dlerror().map { String(cString: $0) } ?? bridge.lastPathComponent
            throw LibraryError("Cannot load Kasper decoder. Check the engine installation. \(detail)")
        }
        defer { dlclose(handle) }
        guard let symbol = dlsym(handle, "afterkey_kasper_v1") else {
            throw LibraryError("Incompatible Kasper decoder. Rebuild the engine.")
        }
        let run = unsafeBitCast(symbol, to: Run.self)
        return try loaded.withLock { cached in
            try Task.checkCancellation()
            if cached == nil {
                let pair = ModelPair()
                for name in ["s42", "s137"] {
                    try Task.checkCancellation()
                    try pair.load(models.appendingPathComponent(name), compute: compute)
                }
                cached = pair
            }
            do { return try predict(run, wav: wav, pair: cached!, progress: progress) }
            catch {
                cached = nil
                throw error
            }
        }
    }

    private func predict(_ run: Run, wav: URL, pair: ModelPair,
                         progress: @Sendable (Double) -> Void) throws -> [PianoNote] {
        try withoutActuallyEscaping(progress) { report in
            let session = Session(pair: pair, progress: report)
            // Rust invokes both callbacks synchronously and never retains the context.
            let status = run(
                wav.path, ffmpeg?.path, Unmanaged.passUnretained(session).toOpaque(),
                { context, index, count, input, output in
                    let session = Unmanaged<Session>.fromOpaque(context).takeUnretainedValue()
                    do {
                        try Task.checkCancellation()
                        try autoreleasepool {
                            try session.pair.predict(index / (count / 2), input: input, output: output)
                        }
                        session.progress(Double(index + 1) / Double(count))
                        return true
                    } catch {
                        session.failure = error
                        return false
                    }
                },
                { context, pitch, start, end, velocity in
                    let session = Unmanaged<Session>.fromOpaque(context).takeUnretainedValue()
                    session.notes.append(PianoNote(
                        pitch: Int(pitch), start: start, end: end, velocity: Int(velocity)))
                })
            try Task.checkCancellation()
            if let error = session.failure { throw error }
            switch status {
            case 0: return session.notes
            case 1: throw LibraryError("Cannot read canonical mono WAV. Check the recording and FFmpeg.")
            case 2: throw LibraryError("Invalid Kasper probabilities. Check both model packages.")
            default: throw LibraryError("Kasper decoding failed (\(status)).")
            }
        }
    }
}

// ABI shared with kit/rust/src/lib.rs. Increment the symbol version on any layout change.
private typealias Predict = @convention(c) (
    UnsafeMutableRawPointer, Int, Int, UnsafePointer<UInt16>, UnsafeMutablePointer<Float>
) -> Bool
private typealias Emit = @convention(c) (UnsafeMutableRawPointer, UInt8, Double, Double, UInt8) -> Void
private typealias Run = @convention(c) (
    UnsafePointer<CChar>, UnsafePointer<CChar>?, UnsafeMutableRawPointer, Predict, Emit
) -> Int32

private final class Session {
    let progress: @Sendable (Double) -> Void
    var failure: Error?
    var notes = [PianoNote]()
    let pair: ModelPair

    init(pair: ModelPair, progress: @escaping @Sendable (Double) -> Void) {
        self.pair = pair
        self.progress = progress
    }
}

// MLModel lacks Sendable. All access, including inference, is confined to loaded.withLock.
private final class ModelPair: @unchecked Sendable {
    private var models = [MLModel]()
    private var temporary = [URL]()

    deinit {
        models.removeAll()
        for url in temporary { try? FileManager.default.removeItem(at: url) }
    }

    func load(_ base: URL, compute: KasperEngine.Compute) throws {
        var url = base.appendingPathExtension("mlmodelc")
        if !FileManager.default.fileExists(atPath: url.path) {
            let source = base.appendingPathExtension("mlpackage")
            guard FileManager.default.fileExists(atPath: source.path) else {
                throw LibraryError("Missing Kasper model \(source.lastPathComponent). Install both ensemble members.")
            }
            url = try MLModel.compileModel(at: source)
            temporary.append(url)
        }
        let configuration = MLModelConfiguration()
        configuration.computeUnits = compute == .cpu ? .cpuOnly : .all
        models.append(try MLModel(contentsOf: url, configuration: configuration))
    }

    func predict(_ member: Int, input: UnsafePointer<UInt16>, output: UnsafeMutablePointer<Float>) throws {
        let samples = try MLMultiArray(shape: [2, 80000], dataType: .float16)
        samples.withUnsafeMutableBytes { bytes, _ in
            bytes.copyMemory(from: UnsafeRawBufferPointer(start: input, count: 320000))
        }
        let features = try MLDictionaryFeatureProvider(dictionary: ["samples": samples])
        let prediction = try models[member].prediction(from: features)
        // Packed labels.py order swaps the last two heads relative to export.py.
        var start = 0
        for name in ["onset", "offset", "frame", "velocity", "pedal", "key_offset", "key_frame"] {
            let width = name == "pedal" ? 3 : 88
            guard let array = prediction.featureValue(for: name)?.multiArrayValue,
                  array.dataType == .float16, array.shape.map(\.intValue) == [250, width] else {
                throw LibraryError("Unexpected Kasper output for \(name). Check the model version.")
            }
            array.withUnsafeBytes { bytes in
                let values = bytes.bindMemory(to: Float16.self)
                let strides = array.strides.map(\.intValue)
                for row in 0..<250 {
                    for col in 0..<width {
                        output[row * 531 + start + col] = Float(values[row * strides[0] + col * strides[1]])
                    }
                }
            }
            start += width
        }
    }
}
