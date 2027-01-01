// Run "swift mac/clean-launch.swift" after ./mac/build. No active Keyframe
// instance or service may be present. Only the new instance is asked to quit.
import AppKit

struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

func portFree() -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = UInt16(18746).bigEndian
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    return withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) < 0 && errno == ECONNREFUSED
        }
    }
}

func run(_ tool: String, _ args: [String]) throws -> Data {
    let process = Process(), pipe = Pipe()
    process.executableURL = URL(filePath: tool)
    process.arguments = args
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw Failure("Failed to run \(tool)") }
    return data
}

func api(_ path: String, form: [String] = []) throws -> Data {
    try run("/usr/bin/curl", ["-q", "-fsS", "--noproxy", "*", "--max-time", "5"] + form
        + ["http://127.0.0.1:18746/api/\(path)"])
}

@MainActor
func test() async throws {
    let files = FileManager.default
    let bundle: URL
    switch Array(CommandLine.arguments.dropFirst()) {
    case []:
        bundle = URL(filePath: #filePath).deletingLastPathComponent().appending(path: ".build/Keyframe.app")
    case ["--installed"]:
        bundle = files.homeDirectoryForCurrentUser.appending(path: "Applications/Keyframe.app")
    default:
        throw Failure("Usage: swift mac/clean-launch.swift [--installed]")
    }
    guard NSRunningApplication.runningApplications(withBundleIdentifier: "local.pianolab.Keyframe").isEmpty,
          portFree() else { throw Failure("Quit Keyframe and free port 18746 first.") }
    _ = try run("/usr/bin/codesign", ["--verify", "--strict", bundle.path])
    let scratch = files.temporaryDirectory.appending(path: "Keyframe \(UUID())")
    try files.createDirectory(at: scratch, withIntermediateDirectories: false)
    let audio = scratch.appending(path: "silence.m4a")
    _ = try run("/usr/bin/env", ["ffmpeg", "-v", "error", "-f", "lavfi", "-i",
                                "anullsrc=r=44100:cl=mono", "-t", "2", audio.path])
    let config = NSWorkspace.OpenConfiguration()
    config.activates = false
    config.createsNewApplicationInstance = true
    config.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "PIANO_LAB_DATA": scratch.path]
    let app = try await NSWorkspace.shared.openApplication(at: bundle, configuration: config)
    var failure: Error?
    do {
        let marker = scratch.appending(path: "collection_id")
        for _ in 0..<200 where !files.fileExists(atPath: marker.path) {
            try await Task.sleep(for: .milliseconds(100))
        }
        guard let expected = try? String(contentsOf: marker, encoding: .utf8),
              let health = try JSONSerialization.jsonObject(with: api("health")) as? [String: Any],
              health["service"] as? String == "keyframe", health["api_major"] as? Int == 1,
              health["ready"] as? Bool == true,
              health["collection_id"] as? String == expected.trimmingCharacters(in: .whitespacesAndNewlines)
        else { throw Failure("Fresh collection failed service verification.") }
        _ = try api("clips", form: ["-F", "file=@\(audio.path)"])
        guard let rows = try JSONSerialization.jsonObject(with: api("recents")) as? [[String: Any]],
              rows.count == 1, rows.first?["name"] as? String == audio.lastPathComponent
        else { throw Failure("Synthetic AAC import failed.") }
    } catch { failure = error }
    app.terminate()
    for _ in 0..<100 where !app.isTerminated || !portFree() {
        try await Task.sleep(for: .milliseconds(100))
    }
    guard app.isTerminated && portFree() else { throw Failure("App or owned service still running.") }
    try files.removeItem(at: scratch)
    if let failure { throw failure }
    print("LaunchServices, clean PATH, collection identity, silent AAC import and idle quit passed.")
}

do {
    try await test()
} catch {
    print(error)
    exit(1)
}
