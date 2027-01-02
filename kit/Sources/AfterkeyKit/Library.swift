import CryptoKit
import Foundation

private var files: FileManager { .default }

func directory(_ url: URL) throws {
    try files.createDirectory(at: url, withIntermediateDirectories: true,
                              attributes: [.posixPermissions: 0o700])
}

func save<T: Encodable>(_ value: T, to url: URL) throws {
    try JSONEncoder().encode(value).write(to: url, options: .atomic)
}

private func load<T: Decodable>(_ url: URL) throws -> T {
    try JSONDecoder().decode(T.self, from: Data(contentsOf: url))
}

func checksum(_ data: Data) -> String {
    SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

private func checked(_ id: String) throws -> String {
    guard id.count == 64 || id.count == 32, id.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
    else { throw LibraryError("Invalid library identifier.") }
    return id
}

func identifier() -> String { UUID().uuidString.lowercased().replacingOccurrences(of: "-", with: "") }

/// Complete recording and immutable version directories are published by same-volume rename.
/// Mutable job snapshots are independent, so readers never contend with inference.
public struct Library: Sendable {
    public let root: URL
    let media: Media

    public init(root: URL, media: Media) throws {
        self.root = root
        self.media = media
        try directory(root)
        let marker = root.appending(path: "afterkey-v1")
        if !files.fileExists(atPath: marker.path) {
            guard try files.contentsOfDirectory(atPath: root.path).isEmpty else {
                throw LibraryError("Choose an empty folder or an existing native Afterkey library.")
            }
            try Data().write(to: marker, options: .withoutOverwriting)
        }
        for name in ["recordings", "jobs", "staging"] { try directory(root.appending(path: name)) }
    }

    func stage() throws -> URL {
        let folder = root.appending(path: "staging/\(identifier())")
        try directory(folder)
        return folder
    }

    func folder(_ clip: String) throws -> URL { try root.appending(path: "recordings/\(checked(clip))") }

    func destination(_ version: Version) throws -> URL {
        try folder(version.clip).appending(path: "versions/\(checked(version.result))")
    }

    public func ingest(_ source: URL) throws -> Recording {
        guard source.isFileURL, try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true
        else { throw LibraryError("Choose a local audio file.") }
        let temp = try stage()
        defer { try? files.removeItem(at: temp) }
        let copy = temp.appending(path: "source")
        try files.copyItem(at: source.resolvingSymlinksInPath(), to: copy)
        let file = try FileHandle(forReadingFrom: copy)
        defer { try? file.close() }
        var digest = SHA256()
        while let block = try file.read(upToCount: 1024 * 1024) {
            try Task.checkCancellation()
            digest.update(data: block)
        }
        let id = digest.finalize().map { String(format: "%02x", $0) }.joined()
        let target = try folder(id)
        if files.fileExists(atPath: target.path) {
            // Bring a reused take back into the menu's ten most recent rows.
            var row = try recording(id)
            row.reimported = Date()
            try save(row, to: target.appending(path: "recording.json"))
            return row
        }
        let duration = try media.convert(copy, to: temp.appending(path: "input.wav"),
                                         listening: temp.appending(path: "original.wav"))
        let row = Recording(id: id, name: source.lastPathComponent, duration: duration, created: Date())
        try save(row, to: temp.appending(path: "recording.json"))
        try directory(temp.appending(path: "versions"))
        try Task.checkCancellation()
        do { try files.moveItem(at: temp, to: target) }
        catch where files.fileExists(atPath: target.path) { return try recording(id) }
        return row
    }

    public func recording(_ clip: String) throws -> Recording {
        let info: Recording = try load(folder(clip).appending(path: "recording.json"))
        guard info.id == clip, info.duration > 0, info.duration <= Double(UInt32.max) / 44100 else {
            throw LibraryError("Invalid recording metadata.")
        }
        return info
    }

    public func recordings() throws -> [Recording] {
        try files.contentsOfDirectory(atPath: root.appending(path: "recordings").path)
            .filter { !$0.hasPrefix(".") }.compactMap { try? recording($0) }
            .sorted { ($0.reimported ?? $0.created) > ($1.reimported ?? $1.created) }
    }

    public func history(_ clip: String) throws -> [Transcript] {
        try files.contentsOfDirectory(atPath: folder(clip).appending(path: "versions").path)
            .filter { !$0.hasPrefix(".") }.compactMap { try? transcript(Version(clip: clip, result: $0)) }
            .sorted { $0.created > $1.created }
    }

    public func transcript(_ version: Version) throws -> Transcript {
        let result: Transcript = try load(destination(version).appending(path: "result.json"))
        guard result.version == version else { throw LibraryError("Result identity mismatch.") }
        return result
    }

    public func audio(_ version: Version) throws -> (original: URL, piano: URL) {
        let original = try folder(version.clip).appending(path: "original.wav")
        let piano = try destination(version).appending(path: "piano.wav")
        guard [original, piano].allSatisfy({ files.isReadableFile(atPath: $0.path) })
        else { throw LibraryError("Audio unavailable. Retry transcription.") }
        return (original, piano)
    }

    public func midi(_ version: Version, selection: Range<Double>? = nil) throws -> Data {
        if let selection {
            guard selection.lowerBound >= 0, selection.upperBound <= (try recording(version.clip)).duration,
                  !selection.isEmpty else { throw LibraryError("Selection outside recording.") }
            return try Media.midi(transcript(version).notes, selection: selection)
        }
        // Preserve the original bytes across encoder upgrades. A damaged
        // copy can be reconstructed from the same immutable notes only.
        let result = try transcript(version)
        if let expected = result.midiSHA256,
           let data = try? Data(contentsOf: destination(version).appending(path: "notes.mid")),
           checksum(data) == expected { return data }
        return try Media.midi(result.notes)
    }

    func snapshotURL(_ id: String) throws -> URL { try root.appending(path: "jobs/\(checked(id)).json") }
    func persist(_ job: JobSnapshot) throws { try save(job, to: snapshotURL(job.id)) }

    public func job(_ id: String) throws -> JobSnapshot {
        let status: JobSnapshot = try load(snapshotURL(id))
        guard status.id == id, (0...1).contains(status.progress) else { throw LibraryError("Job identity mismatch.") }
        return status
    }

    public func jobs() throws -> [JobSnapshot] {
        try files.contentsOfDirectory(atPath: root.appending(path: "jobs").path)
            .filter { $0.hasSuffix(".json") && !$0.hasPrefix(".") }.compactMap { try? job(String($0.dropLast(5))) }
            .sorted { $0.created < $1.created }
    }

    public func requestCancellation(_ id: String) throws {
        guard try !job(id).stage.terminal else { return }
        try Data().write(to: snapshotURL(id).appendingPathExtension("cancel"), options: .atomic)
    }

    func cancellationRequested(_ id: String) throws -> Bool {
        try files.fileExists(atPath: snapshotURL(id).appendingPathExtension("cancel").path)
    }
}
