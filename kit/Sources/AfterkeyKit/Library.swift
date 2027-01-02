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

func load<T: Decodable>(_ url: URL) throws -> T {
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
        let id = try digest(copy)
        let target = try folder(id)
        if files.fileExists(atPath: target.path) {
            var row = try recording(id)
            let original = target.appending(path: "source")
            if !files.fileExists(atPath: original.path) {
                try files.moveItem(at: copy, to: original)
            } else if try digest(original) != id {
                // Preserve damaged bytes separately. Only restore from a verified exact reimport.
                try files.linkItem(at: original, to: target.appending(path: "source-damaged-\(identifier())"))
                try install(copy, at: original)
            }
            try directory(target.appending(path: "versions"))
            try restoreListening(row, input: canonical(row))
            return try includeInRecent {
                row.reimported = Date()
                try save(row, to: target.appending(path: "recording.json"))
                return row
            }
        }
        let input = temp.appending(path: "input.wav")
        let listening = temp.appending(path: "original.wav")
        let duration = try media.convert(copy, to: input, listening: listening)
        try stamp(input)
        try stamp(listening)
        try directory(temp.appending(path: "versions"))
        try Task.checkCancellation()
        return try includeInRecent {
            if files.fileExists(atPath: target.path) { return try recording(id) }
            let row = Recording(id: id, name: source.lastPathComponent, duration: duration, created: Date())
            try save(row, to: temp.appending(path: "recording.json"))
            try files.moveItem(at: temp, to: target)
            return row
        }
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

    func versions(_ clip: String) throws -> [Version] {
        let directory = try folder(clip).appending(path: "versions")
        do {
            return try files.contentsOfDirectory(atPath: directory.path)
                .filter { !$0.hasPrefix(".") }.map { Version(clip: clip, result: $0) }
        } catch CocoaError.fileReadNoSuchFile {
            _ = try recording(clip)
            return []
        }
    }

    public func history(_ clip: String) throws -> [Transcript] {
        try versions(clip).compactMap { try? transcript($0) }.sorted { $0.created > $1.created }
    }

    public func transcript(_ version: Version) throws -> Transcript {
        let result: Transcript = try load(destination(version).appending(path: "result.json"))
        guard result.version == version else { throw LibraryError("Result identity mismatch.") }
        try result.notes.forEach(Media.validate)
        return result
    }

    public func midi(_ version: Version, selection: Range<Double>? = nil) throws -> Data {
        if let selection {
            guard selection.lowerBound >= 0, selection.upperBound <= (try recording(version.clip)).duration,
                  !selection.isEmpty else { throw LibraryError("Selection outside recording.") }
        }
        return try midi(transcript(version), selection: selection)
    }

    func midi(_ result: Transcript, restoring: Bool = false, selection: Range<Double>? = nil) throws -> Data {
        let path = try destination(result.version).appending(path: "notes.mid")
        let existing: Data?
        do { existing = try Data(contentsOf: path) }
        catch CocoaError.fileReadNoSuchFile { existing = nil }
        catch {
            // Never replace unreadable bytes on the assumption that they are damaged.
            if restoring || result.midiSHA256 == nil { throw error }
            existing = nil
        }
        // A selection relies on the notes, so verify the full performance first.
        if selection == nil, let existing, checksum(existing) == result.midiSHA256 { return existing }
        let regenerated = try Media.midi(result.notes)
        if let expected = result.midiSHA256, checksum(regenerated) != expected {
            throw LibraryError("Saved notes cannot reproduce this MIDI. Restore the version from backup.")
        }
        if result.midiSHA256 == nil, let existing, existing != regenerated {
            throw LibraryError("Unverified MIDI differs from saved notes. Check the version backup.")
        }
        if restoring && existing != regenerated { try regenerated.write(to: path, options: .atomic) }
        if let selection { return try Media.midi(result.notes, selection: selection) }
        return regenerated
    }

    func snapshotURL(_ id: String) throws -> URL { try root.appending(path: "jobs/\(checked(id)).json") }
    func persist(_ job: JobSnapshot) throws { try save(job, to: snapshotURL(job.id)) }

    public func job(_ id: String) throws -> JobSnapshot {
        var status: JobSnapshot = try load(snapshotURL(id))
        // Older v1 snapshots encoded incomplete asset repair as done with a warning.
        if status.stage == .done, status.message != nil { status.stage = .partial }
        guard status.id == id, (0...1).contains(status.progress),
              status.version == nil || status.version?.clip == status.clip else {
            throw LibraryError("Job identity mismatch.")
        }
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
