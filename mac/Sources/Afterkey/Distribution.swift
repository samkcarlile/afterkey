import Foundation

enum Distribution {
    static let packaged = Bundle.main.object(forInfoDictionaryKey: "Standalone") as? Bool == true

    // The development API and the bundled workbench have different capabilities.
    static let port = packaged ? 18747 : 18746

    static func configure(_ process: Process, root: URL, action: String, arguments: [String] = []) {
        process.currentDirectoryURL = root
        process.executableURL = root.appending(path: "bin/python3.12")
        process.arguments = ["-IBS", root.appending(path: "runtime.py").path, action] + arguments
        process.environment = (process.environment ?? ProcessInfo.processInfo.environment).filter {
            ["HOME", "TMPDIR", "USER", "LANG", "PIANO_LAB_DATA"].contains($0.key)
        }
    }
}
