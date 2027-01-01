import Foundation

enum Diagnostics {
    static func report(checkout: URL, store: URL) async -> String {
        await Task.detached(priority: .utility) {
            let command = Process()
            command.executableURL = checkout.appending(path: "mac/doctor")
            command.currentDirectoryURL = checkout
            var environment = ProcessInfo.processInfo.environment
            environment["PIANO_LAB_DATA"] = store.path
            if let path = Bundle.main.object(forInfoDictionaryKey: "ToolPath") as? String {
                environment["PATH"] = path
            }
            command.environment = environment
            if Distribution.packaged {
                Distribution.configure(command, root: checkout, action: "doctor")
            }
            let pipe = Pipe()
            command.standardOutput = pipe
            command.standardError = FileHandle.nullDevice
            let fallback = Distribution.packaged ? "Check the installation and reopen Afterkey." : "Cannot run mac/doctor. Rebuild with ./mac/build from the current checkout."
            do {
                try command.run()
                let data = try pipe.fileHandleForReading.readToEnd()
                command.waitUntilExit()
                guard let data, !data.isEmpty else { return fallback }
                return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            } catch {
                return fallback
            }
        }.value
    }
}
