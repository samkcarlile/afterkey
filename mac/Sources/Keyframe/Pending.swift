import Foundation

/// Only imported clips are recoverable. Never retain source URLs or display names.
actor Pending {
    private let directory: URL

    init(store: URL) {
        directory = store.appending(path: "keyframe-pending", directoryHint: .isDirectory)
    }

    private func valid(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 128 &&
            id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    func load() throws -> [String] {
        do {
            return try FileManager.default.contentsOfDirectory(atPath: directory.path)
                .filter(valid).sorted()
        } catch CocoaError.fileReadNoSuchFile { return [] }
    }

    func begin(_ id: String) throws {
        guard valid(id) else { throw ServiceError(message: "Invalid recording ID.") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try Data().write(to: directory.appending(path: id), options: .atomic)
    }

    func finish(_ id: String) throws {
        guard valid(id) else { return }
        let path = directory.appending(path: id).path
        if unlink(path) != 0 && errno != ENOENT {
            throw ServiceError(message: "Could not clear recovery marker.")
        }
    }
}
