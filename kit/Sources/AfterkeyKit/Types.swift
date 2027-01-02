import Foundation

public struct PianoNote: Codable, Sendable, Equatable {
    public let pitch: Int
    public let start, end: Double
    public let velocity: Int

    public init(pitch: Int, start: Double, end: Double, velocity: Int) {
        self.pitch = pitch
        self.start = start
        self.end = end
        self.velocity = velocity
    }
}

public protocol TranscriptionEngine: Sendable {
    func releaseResources()
    func transcribe(_ wav: URL, progress: @Sendable (Double) -> Void) throws -> [PianoNote]
}

extension TranscriptionEngine {
    public func releaseResources() {}
}

public struct LibraryError: LocalizedError {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct Recording: Codable, Sendable {
    public let id, name: String
    public let duration: Double
    public let created: Date
    public internal(set) var reimported: Date?
}

public struct Version: Codable, Sendable, Equatable {
    public let clip, result: String
    public init(clip: String, result: String) {
        self.clip = clip
        self.result = result
    }
}

public struct Transcript: Codable, Sendable {
    public let version: Version
    public let engine: String
    public let created: Date
    public let notes: [PianoNote]
    public let midiSHA256: String?
}

public struct JobSnapshot: Codable, Sendable {
    public enum Stage: String, Codable, Sendable {
        case queued, transcribing, rendering, done, failed, cancelled
        /// MIDI is exportable, but one or more derived assets remain incomplete.
        case partial

        public var terminal: Bool {
            switch self {
            case .queued, .transcribing, .rendering: false
            case .done, .partial, .failed, .cancelled: true
            }
        }
    }

    public let id, clip, engine: String
    public let created: Date
    public internal(set) var stage = Stage.queued
    public internal(set) var progress = 0.0
    public internal(set) var version: Version?
    public internal(set) var message: String?
    public internal(set) var reused = false
}
