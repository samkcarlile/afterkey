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
    private var interrupted: [JobSnapshot]?
    private var failures: [String: JobSnapshot] = [:]
    private var observers: [String: [UUID: AsyncStream<JobSnapshot>.Continuation]] = [:]

    public init(library: Library, engine: any TranscriptionEngine, revision: String) throws {
        lease = try Lease(library.root)
        self.library = library
        self.engine = engine
        self.revision = revision
    }

    /// Only the lease holder can create jobs. Ordinary submissions discover
    /// interrupted work once, leaving unrelated clips alone until recover().
    @discardableResult
    public func recover() throws -> [String] {
        interrupted = nil
        var ids = try pendingJobs().map(resume)
        // Migrate pre-consolidation menu bar markers after durable submission.
        for name in ["afterkey-pending", "keyframe-pending"] {
            let folder = library.root.appending(path: name)
            guard FileManager.default.fileExists(atPath: folder.path) else { continue }
            for clip in try FileManager.default.contentsOfDirectory(atPath: folder.path) {
                let marker = folder.appending(path: clip)
                guard (try? marker.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
                      (try? library.recording(clip)) != nil else { continue }
                if !ids.contains(where: { (try? status($0).clip) == clip }) {
                    ids.append(try submit(clip))
                }
                unlink(marker.path)
            }
        }
        return ids
    }

    private func pendingJobs() throws -> [JobSnapshot] {
        if interrupted == nil {
            let active = Set(queue.map(\.id))
            interrupted = try library.jobs().filter { !$0.stage.terminal && !active.contains($0.id) }
        }
        return interrupted ?? []
    }

    private func resume(_ snapshot: JobSnapshot) throws -> String {
        var job = snapshot
        let version = job.version ?? Version(clip: job.clip, result: job.id)
        if version.clip == job.clip, (try? library.transcript(version)) != nil {
            // Publication wins even if interrupted before persisting .rendering.
            job.version = version
            job.reused = true
        } else if job.version != nil || job.engine != revision {
            job.stage = .failed
            job.message = job.version == nil ? "Engine changed. Retry with the installed version."
                : "Selected transcription unavailable."
        } else if try library.cancellationRequested(job.id) {
            job.stage = .cancelled
        }
        failures[job.id] = nil
        if job.stage.terminal {
            try library.persist(job)
        } else {
            job.stage = .queued
            job.progress = 0
            _ = try enqueue(job)
        }
        interrupted?.removeAll { $0.id == job.id }
        return job.id
    }

    public func submit(_ clip: String, refresh: Bool = false) throws -> String {
        _ = try library.recording(clip)
        if let active = queue.first(where: { $0.clip == clip && !$0.reused && $0.engine == revision }) {
            return active.id
        }
        if let pending = try pendingJobs().first(where: {
            guard $0.clip == clip, !$0.reused, $0.engine == revision, $0.version == nil else { return false }
            let version = Version(clip: clip, result: $0.id)
            return (try? library.transcript(version)) == nil
        }) {
            let id = try resume(pending)
            if try !status(id).stage.terminal { return id }
        }
        if !refresh, let hit = try library.summaries(clip).first(where: { $0.engine == revision }) {
            return try scheduleRepair(hit.version, engine: hit.engine)
        }
        return try enqueue(JobSnapshot(id: identifier(), clip: clip, engine: revision, created: Date()))
    }

    /// An explicit version never follows a newer publication or invokes inference.
    public func repair(_ version: Version) throws -> String {
        return try scheduleRepair(version, engine: library.transcript(version).engine)
    }

    private func scheduleRepair(_ version: Version, engine: String) throws -> String {
        if let active = queue.first(where: { $0.version == version }) { return active.id }
        if let pending = try pendingJobs().first(where: {
            $0.clip == version.clip && ($0.version == version || ($0.version == nil && $0.id == version.result))
        }) { return try resume(pending) }
        return try enqueue(JobSnapshot(id: identifier(), clip: version.clip, engine: engine,
                                       created: Date(), version: version, reused: true))
    }

    public func retry(_ id: String) throws -> String {
        let job = try status(id)
        guard job.stage == .failed || job.stage == .cancelled || (job.stage == .done && job.message != nil)
        else { throw LibraryError("Retry requires a failed, cancelled or incomplete job.") }
        if let version = job.version { return try repair(version) }
        return try submit(job.clip, refresh: true)
    }

    public func status(_ id: String) throws -> JobSnapshot {
        if let active = queue.first(where: { $0.id == id }) ?? failures[id] { return active }
        return try library.job(id)
    }

    /// Replay the current state without racing the next transition. Consumers
    /// may detach independently. Other processes read the durable snapshots.
    public func updates(_ id: String) throws -> AsyncStream<JobSnapshot> {
        let current = try status(id)
        guard current.stage.terminal || queue.contains(where: { $0.id == id }) else {
            throw LibraryError("Interrupted job. Run recovery first.")
        }
        let (stream, continuation) = AsyncStream<JobSnapshot>.makeStream(bufferingPolicy: .bufferingNewest(16))
        continuation.yield(current)
        if current.stage.terminal {
            continuation.finish()
        } else {
            let token = UUID()
            observers[id, default: [:]][token] = continuation
            continuation.onTermination = { [weak self] _ in
                Task { await self?.detach(id, token) }
            }
        }
        return stream
    }

    private func detach(_ id: String, _ token: UUID) {
        observers[id]?[token] = nil
    }

    private func enqueue(_ item: JobSnapshot) throws -> String {
        try library.persist(item)
        queue.append(item)
        if queue.count == 1 { Task { await drain() } }
        return item.id
    }

    private func drain() async {
        defer { engine.releaseResources() }
        while let item = queue.first {
            let (events, sink) = AsyncStream<JobSnapshot>.makeStream()
            let work = Task.detached { [library, engine] in
                defer { sink.finish() }
                library.process(item, engine: engine) { sink.yield($0) }
            }
            // Only the running job needs an out-of-process cancellation check.
            let monitor = Task {
                while !Task.isCancelled {
                    if (try? library.cancellationRequested(item.id)) == true {
                        work.cancel()
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            for await var update in events {
                do { try library.persist(update) }
                catch {
                    if update.stage.terminal {
                        update.stage = .failed
                        update.message = "Could not save job status. \(error.localizedDescription)"
                        failures[item.id] = update
                    }
                }
                queue[0] = update
                for observer in observers[item.id, default: [:]].values {
                    observer.yield(update)
                    if update.stage.terminal { observer.finish() }
                }
                if update.stage.terminal {
                    observers[item.id] = nil
                    break
                }
            }
            monitor.cancel()
            queue.removeFirst()
        }
    }
}

extension Library {
    fileprivate func process(_ initial: JobSnapshot, engine: any TranscriptionEngine,
                             report: @Sendable (JobSnapshot) -> Void) {
        var item = initial
        do {
            if item.version == nil {
                if try cancellationRequested(item.id) { throw CancellationError() }
                let row = try recording(item.clip)
                item.stage = .transcribing
                report(item)
                let running = item
                let notes = try engine.transcribe(canonical(row)) { fraction in
                    var update = running
                    update.progress = min(1, max(0, fraction)) * 0.9
                    report(update)
                }
                try Task.checkCancellation()
                let version = Version(clip: row.id, result: item.id)
                let midi = try Media.midi(notes)
                let result = Transcript(version: version, engine: item.engine, created: Date(),
                                        notes: notes, midiSHA256: checksum(midi))
                if try cancellationRequested(item.id) { throw CancellationError() }
                try publish(result, midi: midi)
                item.version = version
            }
            item.stage = .rendering
            item.progress = 0.9
            report(item)
            if try cancellationRequested(item.id) { throw CancellationError() }
            if let version = item.version { try repair(version) }
            item.progress = 1
            item.stage = .done
        } catch {
            if let version = item.version, (try? midi(version)) != nil {
                item.stage = .done
                item.progress = 1
                item.message = "Transcription saved. Asset repair incomplete. \(error.localizedDescription)"
            } else {
                item.stage = error is CancellationError || Task.isCancelled ? .cancelled : .failed
                item.message = error.localizedDescription
            }
        }
        report(item)
    }
}
