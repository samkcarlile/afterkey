import AfterkeyKit
import Foundation

private let usage = """
./afterkey [--skip-build] [--library DIR] COMMAND
  import FILE | list | history CLIP
  run FILE... | submit CLIP | refresh CLIP | recover | retry JOB | repair CLIP RESULT
  jobs | status JOB | cancel JOB
  notes CLIP RESULT | compare CLIP RESULT_A RESULT_B
  export CLIP RESULT NEW.mid [START END]
./afterkey prepare | build-engine [--test or --compile-models] | test | smoke
"""

// Keep each JSON line intact when multiple jobs report concurrently.
@MainActor
private func emit<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    try FileHandle.standardOutput.write(contentsOf: encoder.encode(value) + Data([10]))
}

private struct InputEvent: Encodable {
    let event, file: String
    let index, elapsedMS: Int
    var clip: String?
    var id: String?
    var error: String?
}

private struct JobEvent: Encodable {
    let job: JobSnapshot
    let elapsedMS: Int

    // Keep snapshot fields at the top level for existing scripts.
    private enum Keys: CodingKey { case event, elapsedMS }
    func encode(to encoder: Encoder) throws {
        try job.encode(to: encoder)
        var fields = encoder.container(keyedBy: Keys.self)
        try fields.encode("job", forKey: .event)
        try fields.encode(elapsedMS, forKey: .elapsedMS)
    }
}

private struct HistoryRow: Encodable {
    let clip, result, engine: String
    let created: Date
    let noteCount: Int

    init(_ summary: ResultSummary) {
        clip = summary.version.clip
        result = summary.version.result
        engine = summary.engine
        created = summary.created
        noteCount = summary.noteCount
    }
}

@main
@MainActor
enum Command {
    static func main() async {
        do { try await execute() }
        catch {
            try? emit(["error": error.localizedDescription])
            exit(1)
        }
    }

    static func execute() async throws {
        var args = Array(CommandLine.arguments.dropFirst())
        let env = ProcessInfo.processInfo.environment
        let root = URL(filePath: env["AFTERKEY_ROOT"] ?? FileManager.default.currentDirectoryPath)
        var path = root.appending(path: ".lab/native")
        if args.first == "--library", args.count >= 3 {
            path = URL(filePath: args[1])
            args.removeFirst(2)
        }
        guard let command = args.first, !["help", "--help", "-h"].contains(command) else {
            print(usage)
            return
        }
        var runtime = Runtime(checkout: root, ffmpeg: URL(filePath: env["AFTERKEY_FFMPEG"] ?? "/opt/homebrew/bin/ffmpeg"))
        if env["AFTERKEY_COMPUTE"] == "cpu" { runtime.compute = .cpu }
        let library = try runtime.open(path)
        func version(_ index: Int = 2) -> Version { Version(clip: args[1], result: args[index]) }
        switch (command, args.count) {
        case ("list", 1): try emit(library.recordings())
        case ("import", 2): try emit(library.ingest(URL(filePath: args[1])))
        case ("history", 2): try emit(library.summaries(args[1]).map(HistoryRow.init))
        case ("jobs", 1): try emit(library.jobs())
        case ("status", 2): try emit(library.job(args[1]))
        case ("cancel", 2):
            try library.requestCancellation(args[1])
            try emit(["requested": args[1]])
        case ("notes", 3): try emit(library.transcript(version()))
        case ("compare", 4):
            try emit(Comparison(library.transcript(version()).notes, library.transcript(version(3)).notes))
        case ("export", 4), ("export", 6):
            var range: Range<Double>?
            if args.count == 6 {
                guard let start = Double(args[4]), let end = Double(args[5]), start < end else {
                    throw LibraryError("Expected START < END in seconds.")
                }
                range = start..<end
            }
            let data = try library.midi(version(), selection: range)
            try data.write(to: URL(filePath: args[3]), options: .withoutOverwriting)
            try emit(["bytes": data.count])
        case ("run", 2...), ("submit", 2), ("refresh", 2), ("retry", 2), ("repair", 3), ("recover", 1):
            let scheduler = try runtime.scheduler(for: library)
            let start = ContinuousClock.now
            let ids: [String]
            switch command {
            case "recover":
                ids = try await scheduler.recover()
                if ids.isEmpty { try emit(["resumed": 0]) }
            case "retry": ids = [try await scheduler.retry(args[1])]
            case "repair": ids = [try await scheduler.repair(version())]
            case "run": ids = []
            default: ids = [try await scheduler.submit(args[1], refresh: command == "refresh")]
            }
            let inputs = command == "run" ? Array(args.dropFirst()) : []
            let requiresComplete = ["repair", "retry", "recover"].contains(command)
            if try await !follow(ids, inputs: inputs, scheduler: scheduler, library: library,
                                 start: start, requiresComplete: requiresComplete) {
                exit(1)
            }
        default: throw LibraryError(usage)
        }
    }

    private static func follow(_ ids: [String], inputs: [String], scheduler: Scheduler,
                               library: Library, start: ContinuousClock.Instant,
                               requiresComplete: Bool) async throws -> Bool {
        try await withThrowingTaskGroup(of: Bool.self) { group in
            var submitted = [String: String]()
            var success = true
            func observe(_ id: String) {
                group.addTask {
                    let updates = try await scheduler.updates(id)
                    for await job in updates {
                        try await emit(JobEvent(job: job, elapsedMS: elapsed(since: start)))
                        if job.stage.terminal {
                            return job.stage == .done || (job.stage == .partial && !requiresComplete)
                        }
                    }
                    return false
                }
            }
            for id in ids { observe(id) }
            for (index, file) in inputs.enumerated() {
                let url = URL(filePath: file)
                try emit(InputEvent(event: "importing", file: url.lastPathComponent,
                                    index: index, elapsedMS: elapsed(since: start)))
                do {
                    // Serialize imports to bound I/O while observers keep reporting.
                    let clip = try await Task.detached { try library.ingest(url) }.value
                    let id: String
                    if let previous = submitted[clip.id] {
                        id = previous
                    } else {
                        id = try await scheduler.submit(clip.id)
                        submitted[clip.id] = id
                        observe(id)
                    }
                    try emit(InputEvent(event: "submitted", file: url.lastPathComponent, index: index,
                                        elapsedMS: elapsed(since: start), clip: clip.id, id: id))
                } catch {
                    success = false
                    try emit(InputEvent(event: "error", file: url.lastPathComponent, index: index,
                                        elapsedMS: elapsed(since: start), error: error.localizedDescription))
                }
            }
            for try await done in group where !done { success = false }
            return success
        }
    }

    nonisolated private static func elapsed(since start: ContinuousClock.Instant) -> Int {
        Int(start.duration(to: .now) / .milliseconds(1))
    }
}
