import Foundation

/// One writer per library. The kernel releases the lease even on an abrupt exit.
private final class Lease {
    let fd: Int32
    init(_ root: URL) throws {
        fd = open(root.appending(path: "afterkey-v1").path, O_RDWR | O_CLOEXEC)
        guard fd >= 0 else { throw LibraryError("Cannot open the library for scheduling.") }
        guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
            close(fd)
            throw LibraryError("Library busy. Use a separate library or wait for the other writer.")
        }
    }
    deinit { close(fd) }
}

public actor Scheduler {
    private let lease: Lease
    private let library: Library
    private let engine: any TranscriptionEngine
    private let revision: String
    private var queue: [JobSnapshot] = []
    private var failures: [String: String] = [:]

    public init(library: Library, engine: any TranscriptionEngine, revision: String) throws {
        lease = try Lease(library.root)
        self.library = library
        self.engine = engine
        self.revision = revision
    }

    /// Interrupted jobs resume from canonical audio. A completed rename wins over
    /// a stale snapshot, including when the app was upgraded between launches.
    @discardableResult
    public func recover() throws -> [String] {
        try recover(clip: nil)
    }

    private func recover(clip: String?) throws -> [String] {
        var ids: [String] = []
        for var item in try library.jobs() where !item.stage.terminal {
            guard clip == nil || item.clip == clip, !queue.contains(where: { $0.id == item.id }) else { continue }
            // Explicit recovery reports every outcome. A new submission
            // joins only work that still needs processing.
            if clip == nil { ids.append(item.id) }
            let version = Version(clip: item.clip, result: item.id)
            if (try? library.transcript(version)) != nil {
                item.stage = .done
                item.version = version
                item.progress = 1
                try library.persist(item)
            } else if item.engine != revision {
                item.stage = .failed
                item.message = "Engine changed. Retry with the installed version."
                try library.persist(item)
            } else {
                item.stage = .queued
                item.progress = 0
                try enqueue(item)
                if clip != nil { ids.append(item.id) }
            }
        }
        return ids
    }

    public func submit(_ clip: String, refresh: Bool = false) throws -> String {
        _ = try library.recording(clip)
        for active in queue where active.clip == clip {
            if try !status(active.id).stage.terminal { return active.id }
        }
        if let interrupted = try recover(clip: clip).first { return interrupted }
        var item = JobSnapshot(id: identifier(), clip: clip, engine: revision, created: Date())
        if !refresh, let hit = try library.history(clip).first, hit.engine == revision,
           (try? library.audio(hit.version)) != nil, (try? library.midi(hit.version)) != nil {
            item.stage = .done
            item.version = hit.version
            item.progress = 1
            item.reused = true
            try library.persist(item)
        } else {
            try enqueue(item)
        }
        return item.id
    }

    public func retry(_ id: String) throws -> String {
        let previous = try status(id)
        guard previous.stage == .failed || previous.stage == .cancelled else {
            throw LibraryError("Retry requires a failed or cancelled job.")
        }
        return try submit(previous.clip, refresh: true)
    }

    public func status(_ id: String) throws -> JobSnapshot {
        if let error = failures[id] { throw LibraryError(error) }
        return try library.job(id)
    }

    private func enqueue(_ item: JobSnapshot) throws {
        try library.persist(item)
        queue.append(item)
        if queue.count == 1 { Task { await drain() } }
    }

    private func drain() async {
        defer { engine.releaseResources() }
        while let item = queue.first {
            let work = Task.detached { [library, engine] in
                try library.process(item, engine: engine)
            }
            let monitor = Task {
                while !Task.isCancelled {
                    if (try? library.cancellationRequested(item.id)) == true {
                        work.cancel()
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            do { try await work.value }
            catch { failures[item.id] = error.localizedDescription }
            monitor.cancel()
            queue.removeFirst()
        }
    }
}

extension Library {
    fileprivate func process(_ initial: JobSnapshot, engine: any TranscriptionEngine) throws {
        var item = initial
        do {
            if try cancellationRequested(item.id) { throw CancellationError() }
            let row = try recording(item.clip)
            let version = Version(clip: row.id, result: item.id)
            let temp = try stage()
            defer { try? FileManager.default.removeItem(at: temp) }
            item.stage = .transcribing
            try persist(item)
            let running = item
            let notes = try engine.transcribe(folder(row.id).appending(path: "input.wav")) { fraction in
                var update = running
                update.progress = min(1, max(0, fraction)) * 0.9
                try? persist(update)
            }
            try Task.checkCancellation()
            item.stage = .rendering
            item.progress = 0.9
            try persist(item)
            let midi = try Media.midi(notes)
            try midi.write(to: temp.appending(path: "notes.mid"))
            try media.render(notes, duration: row.duration, to: temp.appending(path: "piano.wav"))
            let result = Transcript(version: version, engine: item.engine, created: Date(), notes: notes,
                                    midiSHA256: checksum(midi))
            try save(result, to: temp.appending(path: "result.json"))
            try Task.checkCancellation()
            if try cancellationRequested(item.id) { throw CancellationError() }
            try FileManager.default.moveItem(at: temp, to: destination(version))
            item.version = version
            item.progress = 1
            item.stage = .done
        } catch {
            item.stage = error is CancellationError || Task.isCancelled ? .cancelled : .failed
            item.message = error.localizedDescription
        }
        try persist(item)
    }
}
