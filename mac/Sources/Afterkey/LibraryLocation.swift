import Foundation

enum LibraryLocation {
    static func resolve(checkout: URL, environment: [String: String]) throws -> URL {
        if let explicit = environment["PIANO_LAB_DATA"], explicit.hasPrefix("/") {
            return URL(filePath: explicit, directoryHint: .isDirectory)
        }

        // The API, installer and desktop must agree even when a marker is damaged.
        let process = Process()
        process.currentDirectoryURL = checkout
        process.executableURL = checkout.appending(path: ".venv/bin/python")
        process.arguments = ["-B", "-m", "lab.locations"]
        process.environment = environment
        if Distribution.packaged {
            Distribution.configure(process, root: checkout, action: "library")
        }
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let bytes = try pipe.fileHandleForReading.readToEnd()
        process.waitUntilExit()
        guard process.terminationStatus == 0, let bytes, let path = String(data: bytes, encoding: .utf8),
              path.hasPrefix("/"), path.hasSuffix("\n"), !path.dropLast().contains("\n") else {
            throw ServiceError(message: "Could not verify the active library.")
        }
        return URL(filePath: String(path.dropLast()), directoryHint: .isDirectory)
    }
}
