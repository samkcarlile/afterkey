import Foundation

enum LibraryLocation {
    static func resolve(environment: [String: String]) throws -> URL {
        if let path = environment["AFTERKEY_LIBRARY"] {
            guard path.hasPrefix("/") else { throw ServiceError(message: "Use an absolute AFTERKEY_LIBRARY path.") }
            return URL(filePath: path, directoryHint: .isDirectory)
        }
        return URL.applicationSupportDirectory.appending(path: "Afterkey/Native-v1", directoryHint: .isDirectory)
    }
}
