import AfterkeyKit
import Foundation

struct Recent: Identifiable, Sendable {
    struct Result: Sendable {
        let id: String
        let noteCount: Int
        var audioAvailable: Bool
        var isHistorical = false
    }

    let id: String
    let name: String
    let duration: Double
    var result: Result?
    var version: Version? { result.map { Version(clip: id, result: $0.id) } }
}

/// Keep disk reads off the main actor. Viewing and exporting saved results
/// require neither a writer lease nor installed models.
actor Client {
    private let store: URL
    private let runtime: Runtime
    private var library: Library?
    private var scheduler: Scheduler?

    init(store: URL, runtime: Runtime = .current, scheduler: Scheduler? = nil) {
        self.store = store
        self.runtime = runtime
        self.scheduler = scheduler
    }

    func open() throws -> Library {
        if let library { return library }
        let value = try runtime.open(store)
        library = value
        return value
    }

    func verify() throws { _ = try open() }

    func writer() throws -> Scheduler {
        if let scheduler { return scheduler }
        let value = try runtime.scheduler(for: open())
        scheduler = value
        return value
    }

    func recents() throws -> [Recent] {
        let library = try open()
        return try library.recent().map { row in
            let history = (try? library.summaries(row.id)) ?? []
            // Use the same revision preference as a normal submission.
            let preferred = history.first { $0.engine == runtime.revision } ?? history.first
            let result = preferred.map {
                Recent.Result(id: $0.version.result, noteCount: $0.noteCount,
                              audioAvailable: library.audioAvailable($0.version),
                              isHistorical: $0.engine != runtime.revision)
            }
            return Recent(id: row.id, name: row.name, duration: row.duration, result: result)
        }
    }

    // Decoding a large drop mustn't block delivery of an earlier result.
    nonisolated func ingest(_ url: URL) async throws -> String { try await open().ingest(url).id }

    func audioAvailable(_ version: Version) -> Bool { (try? open().audioAvailable(version)) == true }

    func midi(_ version: Version) throws -> Data {
        do { return try open().midi(version) }
        catch let error as LibraryError { throw error }
        catch { throw LibraryError("Version unavailable. Refresh Recent.") }
    }
}
