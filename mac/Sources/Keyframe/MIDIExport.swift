import AppKit
import CryptoKit
import UniformTypeIdentifiers

struct MIDIExport: Sendable {
    let store: URL

    // Keep the stem readable, with room for a discriminator and collision suffix.
    private func stem(_ name: String) -> String {
        let forbidden = CharacterSet.controlCharacters.union(.illegalCharacters)
            .union(.init(charactersIn: "/:\\"))
        let clean = (name as NSString).deletingPathExtension
            .components(separatedBy: forbidden).joined(separator: "-")
        var result = ""
        for character in clean {
            guard result.utf8.count + character.utf8.count <= 160 else { break }
            result.append(character)
        }
        result = result.trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: ".-")))
        return result.isEmpty ? "Recording" : result
    }

    // The lab writes one format-0 track. Reject error pages and truncated files
    // without decoding or rewriting the events.
    private func validate(_ data: Data) throws {
        guard data.count >= 26, data.starts(with: "MThd".utf8),
              data.dropFirst(14).starts(with: "MTrk".utf8),
              data.dropFirst(18).prefix(4).reduce(0, { $0 * 256 + Int($1) }) == data.count - 22,
              data.suffix(3).elementsEqual([0xff, 0x2f, 0]) else {
            throw ServiceError(message: "MIDI is incomplete or invalid. Retry transcription.")
        }
    }

    func prepare(clipID: String, resultID: String, name: String, data: Data) async throws -> URL {
        try validate(data)
        let key = try JSONEncoder().encode([clipID, resultID])
        let digest = SHA256.hash(data: key).map { String(format: "%02x", $0) }.joined()
        let directory = store.appending(path: "exports").appending(path: digest)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: true,
                                  attributes: [.posixPermissions: 0o700])
        let base = "\(stem(name)) - \(digest.prefix(8))"
        let temporary = directory.appending(path: ".\(UUID())")
        var staged = false
        defer { if staged { try? files.removeItem(at: temporary) } }
        for index in 1...999 {
            let suffix = index == 1 ? "" : " (\(index))"
            let url = directory.appending(path: base + suffix + ".mid")
            if !files.fileExists(atPath: url.path) {
                if !staged {
                    try data.write(to: temporary, options: .withoutOverwriting)
                    staged = true
                }
                // Publish complete bytes without overwriting a competing writer.
                if renamex_np(temporary.path, url.path, UInt32(RENAME_EXCL)) == 0 {
                    staged = false
                    return url
                }
                guard errno == EEXIST else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
            }
            // Preserve edits made outside Keyframe and skip symlinks.
            let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            if info.isRegularFile == true, info.isSymbolicLink != true,
               try Data(contentsOf: url) == data { return url }
        }
        throw ServiceError(message: "Too many copies with this name.")
    }

    @MainActor
    func save(_ url: URL) async throws {
        try await save(url) { name in
            let panel = NSSavePanel()
            panel.allowedContentTypes = [.midi]
            panel.nameFieldStringValue = name
            NSApp.activate()
            defer { if NSApp.isActive { NSApp.deactivate() } }
            return await panel.begin() == .OK ? panel.url : nil
        }
    }

    func save(_ url: URL, choose: @MainActor @Sendable (String) async -> URL?) async throws {
        // Snapshot before the panel opens. Finder can edit or delete the copy
        // while the user chooses a destination.
        let data = try Data(contentsOf: url)
        try validate(data)
        guard let destination = await choose(url.lastPathComponent) else { return }
        var relationship = FileManager.URLRelationship.other
        try FileManager.default.getRelationship(
            &relationship, ofDirectoryAt: store.resolvingSymlinksInPath(),
            toItemAt: destination.deletingLastPathComponent().resolvingSymlinksInPath()
        )
        guard relationship == .other else {
            throw ServiceError(message: "Choose a destination outside the Keyframe collection.")
        }
        try data.write(to: destination, options: .atomic)
    }
}
