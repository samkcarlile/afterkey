import Foundation

struct RecordingResult: Decodable, Sendable {
    let id: String
    let noteCount: Int
    let audioAvailable: Bool
    // Older services returned only the current default.
    private(set) var currentDefault: Bool? = nil
    var isHistorical: Bool { currentDefault == false }
}

struct Recent: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let duration: Double
    let results: [String: RecordingResult]
    var kasper: RecordingResult? { results["kasper"] }
}

struct Job: Decodable, Sendable {
    enum Status: String, Decodable { case running, done, error }
    let status: Status
    let stage: String
    let message: String
    let results: [String: String]
    private(set) var cached: [String: Bool]? = nil
}

struct JobUnavailable: LocalizedError {
    var errorDescription: String? { "Job unavailable. Retry transcription." }
}

protocol RecordingService: Sendable {
    func recents() async throws -> [Recent]
    func upload(_ url: URL) async throws -> String
    func submit(_ clip: String) async throws -> String
    func progress(_ job: String) async throws -> Job
}

struct ServiceError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

// A loopback request must never follow a redirect with recording bytes.
final class LocalOnly: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

actor Client: RecordingService {
    private let store: URL
    private let controller: ServiceController?
    let base: URL
    let session: URLSession

    init(store: URL, port: Int, controller: ServiceController? = nil) {
        self.store = store
        self.controller = controller
        base = URL(string: "http://127.0.0.1:\(port)/api/")!
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        config.urlCache = nil
        session = URLSession(configuration: config, delegate: LocalOnly(), delegateQueue: nil)
    }

    deinit { session.invalidateAndCancel() }

    private func bytes(
        _ path: String, json: String? = nil, file: URL? = nil, boundary: String? = nil
    ) async throws -> Data {
        var request = URLRequest(url: base.appending(path: path))
        request.timeoutInterval = file == nil ? 15 : 600
        let data: Data
        let response: URLResponse
        if let file, let boundary {
            request.httpMethod = "POST"
            request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            (data, response) = try await session.upload(for: request, fromFile: file)
        } else {
            if let json {
                request.httpMethod = "POST"
                request.setValue("application/json", forHTTPHeaderField: "Content-Type")
                request.httpBody = Data(json.utf8)
            }
            (data, response) = try await session.data(for: request)
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            if (response as? HTTPURLResponse)?.statusCode == 404 {
                if path.hasPrefix("jobs/") { throw JobUnavailable() }
                if path.contains("/results/") {
                    throw ServiceError(message: "Version unavailable. Refresh Recent or restart the local API after upgrading.")
                }
            }
            let detail = try? JSONDecoder().decode([String: String].self, from: data)["detail"]
            throw ServiceError(message: detail ?? "Local API request failed.")
        }
        return data
    }

    func request<T: Decodable>(
        _ path: String, json: String? = nil, file: URL? = nil, boundary: String? = nil
    ) async throws -> T {
        let data = try await bytes(path, json: json, file: file, boundary: boundary)
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return try decoder.decode(T.self, from: data)
    }

    func verify() async throws {
        if let controller {
            try await controller.ensureReady()
        } else {
            try await ServiceProbe.verify(base: base, store: store, session: session)
        }
    }

    func midi(clip: String, result: String) async throws -> Data {
        try await verify()
        return try await bytes("clips/\(clip)/midi/\(result)")
    }

    func recents() async throws -> [Recent] {
        try await verify()
        return try await request("recents")
    }

    func upload(_ url: URL) async throws -> String {
        struct Clip: Decodable { let id: String }
        guard url.isFileURL, try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw ServiceError(message: "Choose a local audio file.")
        }
        let boundary = UUID().uuidString
        let body = FileManager.default.temporaryDirectory.appending(path: boundary)
        defer { try? FileManager.default.removeItem(at: body) }
        try writeMultipart(url, to: body, boundary: boundary)
        try await verify()
        let clip: Clip = try await request("clips", file: body, boundary: boundary)
        return clip.id
    }

    // Use a private file to keep memory bounded even for long recordings.
    private func writeMultipart(_ url: URL, to body: URL, boundary: String) throws {
        let name = url.lastPathComponent
            .replacingOccurrences(of: "\r", with: "%0D")
            .replacingOccurrences(of: "\n", with: "%0A")
            .replacingOccurrences(of: "\"", with: "%22")
        let disposition = "Content-Disposition: form-data; name=\"file\"; filename=\"\(name)\""
        let header = "--\(boundary)\r\n\(disposition)\r\nContent-Type: application/octet-stream\r\n\r\n"
        guard FileManager.default.createFile(
            atPath: body.path, contents: nil, attributes: [.posixPermissions: 0o600]
        ) else { throw ServiceError(message: "Could not prepare the recording.") }
        let output = try FileHandle(forWritingTo: body)
        defer { try? output.close() }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        try output.write(contentsOf: Data(header.utf8))
        while let block = try input.read(upToCount: 1024 * 1024) {
            try Task.checkCancellation()
            try output.write(contentsOf: block)
        }
        try output.write(contentsOf: Data("\r\n--\(boundary)--\r\n".utf8))
    }

    func submit(_ clip: String) async throws -> String {
        struct Ticket: Decodable { let job: String }
        try await verify()
        let ticket: Ticket = try await request("clips/\(clip)/run", json: #"{"configs":{"kasper":{}}}"#)
        return ticket.job
    }

    func progress(_ job: String) async throws -> Job {
        try await verify()
        return try await request("jobs/\(job)")
    }
}
