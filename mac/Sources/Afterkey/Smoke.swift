import AfterkeyKit
import Foundation

/// Exercise the installed resources without launching a second status item.
func smoke(_ args: [String]) async throws {
    guard args.count == 4 else { throw LibraryError("Expected --smoke FILE LIBRARY") }
    let runtime = Runtime.current
    let library = try runtime.open(URL(filePath: args[3]))
    let recording = try library.ingest(URL(filePath: args[2]))
    let scheduler = try runtime.scheduler(for: library)
    let id = try await scheduler.submit(recording.id)
    for await job in try await scheduler.updates(id) where job.stage.terminal {
        guard job.stage == .done, job.message == nil, let version = job.version else {
            throw LibraryError(job.message ?? "No complete result")
        }
        _ = try library.audio(version)
        let midi = try library.midi(version)
        guard midi.starts(with: "MThd".utf8) else { throw LibraryError("Invalid MIDI") }
        let data = try JSONEncoder().encode(library.transcript(version))
        print(String(decoding: data, as: UTF8.self))
        return
    }
    throw LibraryError("Job observation ended before completion.")
}
