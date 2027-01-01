import Darwin
import Foundation
import Testing
@testable import Keyframe

private func freePort() throws -> Int {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    try #require(fd >= 0)
    defer { close(fd) }
    var address = sockaddr_in()
    address.sin_family = sa_family_t(AF_INET)
    address.sin_addr.s_addr = inet_addr("127.0.0.1")
    var size = socklen_t(MemoryLayout<sockaddr_in>.size)
    try withUnsafeMutablePointer(to: &address) {
        try $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { ptr in
            try #require(bind(fd, ptr, size) == 0)
            try #require(getsockname(fd, ptr, &size) == 0)
        }
    }
    return Int(UInt16(bigEndian: address.sin_port))
}

@Test func missingCheckoutDoesNotFallBackToSystemPython() async throws {
    let absent = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let controller = ServiceController(checkout: absent, store: absent, apiPort: try freePort())
    do {
        try await controller.ensureReady()
        Issue.record("Started without a checkout")
    } catch {
        #expect(error.localizedDescription.contains("Missing API environment"))
    }
    await controller.shutdown()
}

// Set KEYFRAME_SERVICE_FIXTURE=1 with the local Python and web environments installed.
@Test(.enabled(if: ProcessInfo.processInfo.environment["KEYFRAME_SERVICE_FIXTURE"] == "1"))
func ownedAndAttachedServices() async throws {
    let checkout = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let api = try freePort(), web = try freePort()
    try #require(api != web)
    func service(_ directory: URL, from root: URL) -> ServiceController {
        ServiceController(checkout: root, store: directory, apiPort: api, webPort: web)
    }
    let owner = service(store, from: checkout)
    do {
        async let first: Void = owner.ensureReady()
        async let second: Void = owner.ensureReady()
        _ = try await (first, second)
        let attached = service(store, from: store)
        try await attached.ensureReady()
        await #expect(throws: ServiceError.self) { try await attached.workbench(clip: nil) }
        await attached.shutdown()
        let another = store.appending(path: "other")
        let mismatch = service(another, from: checkout)
        let file = store.appending(path: "test.m4a")
        try Data("not audio".utf8).write(to: file)
        let client = Client(store: another, port: api, controller: mismatch)
        await #expect(throws: ServiceError.self) { try await client.upload(file) }
        #expect(!FileManager.default.fileExists(atPath: store.appending(path: "sources").path))
        await mismatch.shutdown()
        #expect(try await Client(store: store, port: api).recents().isEmpty)

        let link = try await owner.workbench(clip: "example")
        #expect(link.absoluteString == "http://127.0.0.1:\(web)/?clip=example")
        let reuse = service(store, from: store)
        #expect(try await reuse.workbench(clip: "example") == link)
        await reuse.shutdown()
        #expect(try await owner.workbench(clip: nil).port == web)
    } catch {
        await owner.shutdown()
        throw error
    }
    await owner.shutdown()
    for port in [api, web] {
        let url = URL(string: "http://127.0.0.1:\(port)/")!
        await #expect(throws: URLError.self) { try await URLSession.shared.data(from: url) }
    }
}

@Test func foreignListenerReceivesOnlyHealthProbe() async throws {
    let server = Process()
    let requests = Pipe()
    server.standardOutput = requests
    server.executableURL = URL(filePath: "/usr/bin/python3")
    server.arguments = ["-u", "-c", """
        from http.server import BaseHTTPRequestHandler, HTTPServer
        class Foreign(BaseHTTPRequestHandler):
            def respond(self):
                print(self.command, self.path)
                self.send_response(200)
                self.end_headers()
                self.wfile.write(b"foreign")
            do_GET = do_POST = respond
            def log_message(self, *args):
                pass
        with HTTPServer(("127.0.0.1", 0), Foreign) as server:
            print(server.server_port)
            server.serve_forever()
        """]
    try server.run()
    defer { if server.isRunning { server.terminate() } }
    let reader = requests.fileHandleForReading
    // A pipe may deliver the digits and trailing newline in separate reads.
    var line = Data()
    while let byte = try reader.read(upToCount: 1), !byte.isEmpty, byte.first != 10 {
        line.append(byte)
    }
    let value = String(decoding: line, as: UTF8.self)
    let port = try #require(Int(value.trimmingCharacters(in: .whitespacesAndNewlines)))
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: store, withIntermediateDirectories: false)
    defer { try? FileManager.default.removeItem(at: store) }
    let file = store.appending(path: "scratch.m4a")
    try Data("synthetic".utf8).write(to: file)
    let controller = ServiceController(checkout: store, store: store, apiPort: port)
    let client = Client(store: store, port: port, controller: controller)
    await #expect(throws: ServiceError.self) { try await client.upload(file) }
    await controller.shutdown()
    #expect(server.isRunning)
    server.terminate()
    server.waitUntilExit()
    #expect(String(decoding: reader.readDataToEndOfFile(), as: UTF8.self) == "GET /api/health\n")
}

@Test func workbenchOpensSelectedResult() {
    let saved = ServiceController.workbenchURL(port: 5173, clip: "example", kasper: "saved")
    #expect(saved.absoluteString == "http://127.0.0.1:5173/?clip=example&kasper=saved")
}
