import Foundation

public struct ResultSummary: Codable, Sendable {
    public let version: Version
    public let engine: String
    public let created: Date
    public let noteCount: Int
}

private struct CachedSummary: Codable {
    let modified: Date
    let summary: ResultSummary
}

extension Library {
    /// A bounded, disposable index. Serialize only publication and cold rebuilds
    /// across processes; never hold the lock while decoding or hashing audio.
    private var recentIndex: URL { root.appending(path: "recent.json") }
    private static let capacity = 10

    private func locked<T>(_ body: () throws -> T) throws -> T {
        let fd = open(root.appending(path: "recordings").path, O_RDONLY | O_CLOEXEC)
        guard fd >= 0 else { throw LibraryError("Cannot access recordings.") }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw LibraryError("Cannot lock recordings.") }
        return try body()
    }

    private func recentRows() throws -> [Recording] {
        if let ids: [String] = try? load(recentIndex),
           let rows = try? ids.map(recording) { return rows }
        let rows = Array(try recordings().prefix(Self.capacity))
        try? save(rows.map(\.id), to: recentIndex)
        return rows
    }

    public func recent(limit: Int = 10) throws -> [Recording] {
        if limit > Self.capacity { return Array(try recordings().prefix(limit)) }
        return try locked { Array(try recentRows().prefix(max(0, limit))) }
    }

    func includeInRecent(_ publish: () throws -> Recording) throws -> Recording {
        try locked {
            let rows = try recentRows()
            // Invalidate before publication so a crash can only force a rebuild.
            if unlink(recentIndex.path) != 0 && errno != ENOENT {
                throw LibraryError("Cannot update Recent. Check library permissions.")
            }
            let row = try publish()
            let ids = [row.id] + rows.map(\.id).filter { $0 != row.id }
            try? save(Array(ids.prefix(Self.capacity)), to: recentIndex)
            return row
        }
    }

    /// Existing v1 results populate a disposable sidecar on first inspection.
    func summary(_ version: Version) throws -> ResultSummary {
        let folder = try destination(version)
        let cache = folder.appending(path: "summary.json")
        let source = folder.appending(path: "result.json")
        let modified = try source.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        if let hit: CachedSummary = try? load(cache),
           hit.modified == modified, hit.summary.version == version { return hit.summary }
        let result = try transcript(version)
        let value = ResultSummary(version: version, engine: result.engine, created: result.created,
                                  noteCount: result.notes.count)
        if let modified { try? save(CachedSummary(modified: modified, summary: value), to: cache) }
        return value
    }

    public func summaries(_ clip: String) throws -> [ResultSummary] {
        try versions(clip).compactMap { try? summary($0) }.sorted { $0.created > $1.created }
    }
}
