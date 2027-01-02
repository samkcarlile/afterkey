import AfterkeyKit
import Foundation

private let usage = """
./afterkey [--library DIR] COMMAND
  import FILE | list | history CLIP
  run FILE... | submit CLIP | refresh CLIP | recover | retry JOB
  jobs | status JOB | cancel JOB
  notes CLIP RESULT | compare CLIP RESULT_A RESULT_B
  export CLIP RESULT NEW.mid [START END]
./afterkey prepare | build-engine [--test or --compile-models] | test | smoke
"""

private func emit<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.dateEncodingStrategy = .iso8601
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    try FileHandle.standardOutput.write(contentsOf: encoder.encode(value) + Data([10]))
}

@main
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
        case ("history", 2): try emit(library.history(args[1]).map(\.version))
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
        case ("run", 2...), ("submit", 2), ("refresh", 2), ("retry", 2), ("recover", 1):
            let scheduler = try runtime.scheduler(for: library)
            var failed = false
            var ids: [String] = []
            switch command {
            case "recover": ids = try await scheduler.recover()
            case "retry": ids = [try await scheduler.retry(args[1])]
            case "run":
                for file in args.dropFirst() {
                    do {
                        let clip = try library.ingest(URL(filePath: file))
                        let id = try await scheduler.submit(clip.id)
                        if !ids.contains(id) { ids.append(id) }
                    } catch {
                        failed = true
                        try emit(["file": URL(filePath: file).lastPathComponent, "error": error.localizedDescription])
                    }
                }
            default: ids = [try await scheduler.submit(args[1], refresh: command == "refresh")]
            }
            if command == "recover" && ids.isEmpty { try emit(["resumed": 0]) }
            for id in ids {
                var last = ""
                while true {
                    let job = try await scheduler.status(id)
                    let key = "\(job.stage)-\(job.progress)"
                    if key != last { try emit(job); last = key }
                    if job.stage.terminal {
                        if job.stage != .done { failed = true }
                        break
                    }
                    try await Task.sleep(for: .milliseconds(75))
                }
            }
            if failed { exit(1) }
        default: throw LibraryError(usage)
        }
    }
}
