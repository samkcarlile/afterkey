import Foundation

enum ServiceProbe {
    private struct Health: Decodable {
        let service: String
        let apiMajor: Int
        let ready: Bool
        let collectionId: String
        let standalone: Bool?
    }

    private static func read(_ url: URL, session: URLSession) async throws -> Data {
        let (bytes, response) = try await session.bytes(for: URLRequest(url: url, timeoutInterval: 2))
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 65536 else { throw URLError(.dataLengthExceedsMaximum) }
            data.append(byte)
        }
        return data
    }

    static func verify(base: URL, store: URL, session: URLSession, web: Bool = false) async throws {
        let data = try await read(base.appending(path: "health"), session: session)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        let health = try decoder.decode(Health.self, from: data)
        // Health publishes the collection marker on the first connection.
        let local = try String(contentsOf: store.appending(path: "collection_id"), encoding: .utf8)
        guard health.service == "afterkey", health.apiMajor == 1, health.ready,
              !Distribution.packaged || health.standalone == true,
              !health.collectionId.isEmpty,
              health.collectionId == local.trimmingCharacters(in: .whitespacesAndNewlines)
        else { throw ServiceError(message: "Cannot verify the Afterkey API and collection.") }
        if web {
            let html = try await read(base.deletingLastPathComponent(), session: session)
            guard String(decoding: html, as: UTF8.self).contains("<title>Afterkey Workbench</title>")
            else { throw URLError(.badServerResponse) }
        }
    }
}

actor ServiceController {
    private enum Kind: String { case api = "Afterkey API", web = "Workbench" }
    private let checkout: URL
    private let store: URL
    private let apiPort: Int
    private let webPort: Int
    private let session: URLSession
    // Attached listeners have no entry here and never receive a shutdown signal.
    private var owned: [Kind: Process] = [:]
    private var closing = false

    init(checkout: URL, store: URL, apiPort: Int = 18746, webPort: Int = 5173) {
        self.checkout = checkout
        self.store = store
        self.apiPort = apiPort
        self.webPort = webPort
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        config.timeoutIntervalForResource = 3
        session = URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    func ensureReady() async throws { try await connect(.api, port: apiPort) }

    func workbench(clip: String?, kasper: String? = nil) async throws -> URL {
        try await ensureReady()
        if Distribution.packaged {
            let base = URL(string: "http://127.0.0.1:\(apiPort)/api/")!
            try await ServiceProbe.verify(base: base, store: store, session: session, web: true)
            return Self.workbenchURL(port: apiPort, clip: clip, kasper: kasper)
        }
        try await connect(.web, port: webPort)
        return Self.workbenchURL(port: webPort, clip: clip, kasper: kasper)
    }

    static func workbenchURL(port: Int, clip: String?, kasper: String?) -> URL {
        let root = URL(string: "http://127.0.0.1:\(port)/")!
        guard let clip else { return root }
        var query = [URLQueryItem(name: "clip", value: clip)]
        if let kasper { query.append(URLQueryItem(name: "kasper", value: kasper)) }
        return root.appending(queryItems: query)
    }

    private func connect(_ kind: Kind, port: Int) async throws {
        let base = URL(string: "http://127.0.0.1:\(port)/api/")!
        let deadline = ContinuousClock.now + .seconds(15)
        var starting: Process?
        while !closing && ContinuousClock.now < deadline {
            try Task.checkCancellation()
            do {
                try await ServiceProbe.verify(base: base, store: store, session: session, web: kind == .web)
                try Task.checkCancellation()
                guard !closing else { throw CancellationError() }
                return
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError where error.code == .cannotConnectToHost {
                // Only connection refusal permits launch. Never replace a listener.
                guard !closing else { throw CancellationError() }
                if let starting {
                    if !starting.isRunning { break }
                } else if let child = owned[kind], child.isRunning {
                    starting = child
                } else {
                    starting = try launch(kind, port: port)
                    owned[kind] = starting
                }
                try await Task.sleep(for: .milliseconds(150))
            } catch {
                throw ServiceError(message: "Port \(port) did not verify as \(kind.rawValue) for this collection. Check Diagnostics.")
            }
        }
        throw ServiceError(message: "\(kind.rawValue) could not start on port \(port). Check Diagnostics.")
    }

    private func launch(_ kind: Kind, port: Int) throws -> Process {
        var env = ProcessInfo.processInfo.environment
        let path = Bundle.main.object(forInfoDictionaryKey: "ToolPath") as? String ?? env["PATH"] ?? ""
        env["PATH"] = path
        env["PIANO_LAB_DATA"] = store.path
        env["PIANO_API"] = "http://127.0.0.1:\(apiPort)"
        env["MPLCONFIGDIR"] = store.appending(path: "mpl").path
        let child = Process()
        child.environment = env
        child.standardInput = Pipe()
        // Never accumulate access logs, recording IDs or worker errors here.
        child.standardOutput = FileHandle.nullDevice
        child.standardError = FileHandle.nullDevice
        let files = FileManager.default
        switch kind {
        case .api:
            if Distribution.packaged {
                Distribution.configure(child, root: checkout, action: "serve", arguments: [String(port)])
                break
            }
            let python = checkout.appending(path: ".venv/bin/python")
            guard files.isExecutableFile(atPath: python.path) else {
                throw ServiceError(message: "Missing API environment. Run setup and rebuild Afterkey.")
            }
            child.currentDirectoryURL = checkout
            child.executableURL = python
            child.arguments = ["-m", "mac.service", String(port)]
        case .web:
            let web = checkout.appending(path: "web")
            let vite = web.appending(path: "node_modules/vite/bin/vite.js")
            let node = path.split(separator: ":").map { String($0) + "/node" }
                .first { $0.hasPrefix("/") && files.isExecutableFile(atPath: $0) }
            guard let node, files.isReadableFile(atPath: vite.path) else {
                throw ServiceError(message: "Workbench needs Node and web dependencies. MIDI export is still available.")
            }
            child.environment?["CI"] = "true" // workbench.mjs owns the EOF handler.
            child.currentDirectoryURL = web
            child.executableURL = URL(filePath: node)
            child.arguments = [checkout.appending(path: "mac/workbench.mjs").path, "--host", "127.0.0.1", "--port", String(port), "--strictPort"]
        }
        do { try child.run() } catch {
            throw ServiceError(message: "Could not launch \(kind.rawValue). Check Diagnostics.")
        }
        return child
    }

    func shutdown() async {
        closing = true
        for child in owned.values where child.isRunning {
            try? (child.standardInput as? Pipe)?.fileHandleForWriting.close()
        }
        // Let an owned API serving browser work finish on its own.
        let deadline = ContinuousClock.now + .seconds(2)
        while owned.values.contains(where: { $0.isRunning }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(50))
        }
        owned.removeAll()
    }
}
