import AfterkeyKit
import Foundation

struct RecordingResult: Decodable, Sendable {
    let id: String
    let noteCount: Int
    let audioAvailable: Bool
    private(set) var currentDefault: Bool? = nil
    var isHistorical: Bool { currentDefault == false }
}

struct Recent: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let duration: Double
    let results: [String: RecordingResult]
    var kasper: RecordingResult? { results["kasper"] }
}

struct Job: Decodable, Sendable {
    enum Status: String, Decodable { case running, done, error }
    let status: Status
    let stage: String
    let message: String
    let results: [String: String]
    private(set) var cached: [String: Bool]? = nil
}

struct JobUnavailable: LocalizedError {
    var errorDescription: String? { "Job unavailable. Retry transcription." }
}

protocol RecordingService: Sendable {
    func restore() async throws -> [String: String]
    func recents() async throws -> [Recent]
    func upload(_ url: URL) async throws -> String
    func submit(_ clip: String) async throws -> String
    func progress(_ job: String) async throws -> Job
}

extension RecordingService {
    func restore() async throws -> [String: String] { [:] }
}

struct ServiceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

protocol BatchRecordingService: RecordingService {
    func submitBatch(_ clips: [String]) async throws -> [String]
}

/// Translate native library snapshots into the panel's presentation model.
actor Client: BatchRecordingService {
    private let store: URL
    private let runtime: Runtime
    private var library: Library?
    private var scheduler: Scheduler?

    init(store: URL, runtime: Runtime = .current) {
        self.store = store
        self.runtime = runtime
    }

    func open() throws -> Library {
        if let library { return library }
        let value = try runtime.open(store)
        library = value
        return value
    }

    func verify() throws { _ = try open() }

    private func writer() throws -> Scheduler {
        if let scheduler { return scheduler }
        let value = try runtime.scheduler(for: open())
        scheduler = value
        return value
    }

    func restore() async throws -> [String: String] {
        let library = try open()
        guard try library.jobs().contains(where: { !$0.stage.terminal }) else { return [:] }
        var tickets: [String: String] = [:]
        for id in try await writer().recover() {
            let job = try library.job(id)
            if job.stage != .done { tickets[job.clip] = id }
        }
        return tickets
    }

    func recents() throws -> [Recent] {
        let library = try open()
        return try library.recordings().prefix(10).map { row in
            var results = [String: RecordingResult]()
            if let latest = try library.history(row.id).first {
                results["kasper"] = RecordingResult(id: latest.version.result, noteCount: latest.notes.count,
                    audioAvailable: (try? library.audio(latest.version)) != nil,
                    currentDefault: latest.engine == runtime.revision)
            }
            return Recent(id: row.id, name: row.name, duration: row.duration, results: results)
        }
    }

    func upload(_ url: URL) throws -> String { try open().ingest(url).id }
    func submit(_ clip: String) async throws -> String { try await writer().submit(clip) }

    func submitBatch(_ clips: [String]) async throws -> [String] {
        var ids: [String] = []
        for clip in clips { ids.append(try await submit(clip)) }
        return ids
    }

    func progress(_ job: String) async throws -> Job {
        let item = try await writer().status(job)
        let status: Job.Status = switch item.stage {
        case .failed, .cancelled: .error
        case .done: .done
        default: .running
        }
        let stage = item.stage == .transcribing ? "Transcribing \(Int(item.progress * 100))%" : item.stage.rawValue
        return Job(status: status, stage: stage, message: item.message ?? "",
                   results: item.version.map { ["kasper": $0.result] } ?? [:], cached: ["kasper": item.reused])
    }

    func midi(clip: String, result: String) throws -> Data {
        do { return try open().midi(Version(clip: clip, result: result)) }
        catch { throw ServiceError(message: "Version unavailable. Refresh Recent.") }
    }
}
