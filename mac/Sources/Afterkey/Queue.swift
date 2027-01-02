import Foundation
import Observation

@MainActor @Observable
final class QueueItem: Identifiable {
    let id = UUID()
    let name: String
    fileprivate enum Work {
        case file(URL)
        case clipboard(ClipboardAudio)
        case imported(String)
        case submitted(clip: String, ticket: String)
    }

    // Only for deduplicating drops within this session. Never persisted.
    fileprivate let url: URL?
    fileprivate var work: Work
    fileprivate(set) var stage = "Queued"
    fileprivate(set) var failure: String?

    var clipID: String? {
        switch work {
        case .file, .clipboard: nil
        case .imported(let clip), .submitted(let clip, _): clip
        }
    }

    fileprivate init(name: String, work: Work) {
        self.name = name
        self.work = work
        if case .file(let source) = work { url = source } else { url = nil }
    }
}

@MainActor @Observable
final class JobQueue {
    private let pending: Pending?
    private var drain: Task<Void, Never>?
    private(set) var finishing = false
    private let service: any RecordingService
    private(set) var items: [QueueItem] = []
    private(set) var recents: [Recent] = []
    private(set) var busy = false
    private(set) var unread = false
    private(set) var error: String?
    private(set) var refreshing = false
    var pasteError: String?
    private(set) var reusedID: String?
    private var visible = false
    private var revision = 0
    private(set) var recentRevision = 0

    init(service: any RecordingService, pending: Pending? = nil) {
        self.pending = pending
        self.service = service
    }

    func start() {
        guard drain == nil, !finishing else { return }
        busy = true
        drain = Task {
            await reload()
            do {
                let tickets = try await service.restore()
                for (clip, ticket) in tickets {
                    let name = recents.first { $0.id == clip }?.name ?? "Interrupted recording"
                    items.append(QueueItem(name: name, work: .submitted(clip: clip, ticket: ticket)))
                }
                for clip in try await pending?.load() ?? [] where tickets[clip] == nil {
                    if Task.isCancelled { break }
                    await recover(clip)
                }
            } catch {
                self.error = "Could not restore interrupted recordings. Check the collection permissions."
            }
            busy = false
            if !Task.isCancelled { schedule() }
        }
    }

    private func recover(_ clip: String) async {
        let row = recents.first { $0.id == clip }
        if let result = row?.kasper, result.audioAvailable, !result.isHistorical {
            do {
                try await pending?.finish(clip)
            } catch {
                let item = QueueItem(name: row?.name ?? "Interrupted recording", work: .imported(clip))
                item.failure = error.localizedDescription
                items.append(item)
            }
        } else if !items.contains(where: { $0.clipID == clip }) {
            // The scheduler reconciles older clips outside the recent ten and
            // coalesces work with any surviving job before inference.
            items.insert(QueueItem(name: row?.name ?? "Interrupted recording", work: .imported(clip)), at: 0)
        }
    }

    func finish() async {
        finishing = true
        while busy { await drain?.value }
    }

    /// Stop observing the worker. Never cancel a shared job or clear its marker.
    func stopWaiting() {
        guard finishing else { return }
        drain?.cancel()
    }

    var visibleRecents: [Recent] {
        recents.filter { row in
            row.kasper != nil || !items.contains { $0.clipID == row.id && $0.failure == nil }
        }
    }

    func opened() {
        visible = true
        unread = false
        refresh()
    }

    func closed() {
        visible = false
        reusedID = nil
        pasteError = nil
    }

    func refresh() {
        Task { await reload() }
    }

    private func reload() async {
        revision += 1
        let current = revision
        refreshing = true
        defer { if current == revision { refreshing = false } }
        do {
            let rows = try await service.recents()
            guard current == revision else { return }
            recents = rows
            recentRevision = current
            error = nil
        } catch {
            guard current == revision else { return }
            self.error = error.localizedDescription
        }
    }

    func enqueue(_ urls: [URL]) {
        enqueue(urls, recordings: [])
    }

    func enqueue(_ urls: [URL], recordings: [ClipboardAudio]) {
        guard !finishing else { return }
        pasteError = nil
        var active = Set(items.compactMap { $0.failure == nil ? $0.url : nil })
        let additions = urls.filter { active.insert($0).inserted }
        let replacements = Set(additions)
        items.removeAll { $0.failure != nil && $0.url.map(replacements.contains) == true }
        items.append(contentsOf: additions.map { QueueItem(name: $0.lastPathComponent, work: .file($0)) })
        for recording in recordings {
            items.append(QueueItem(name: recording.name, work: .clipboard(recording)))
        }
        schedule()
    }

    func run(_ recent: Recent) {
        guard !finishing, !items.contains(where: { $0.clipID == recent.id && $0.failure == nil }) else { return }
        if reusedID == recent.id { reusedID = nil }
        items.removeAll { $0.clipID == recent.id && $0.failure != nil }
        items.append(QueueItem(name: recent.name, work: .imported(recent.id)))
        schedule()
    }

    func dismiss(_ item: QueueItem) {
        guard item.failure != nil else { return }
        items.removeAll { $0.id == item.id }
        if let clip = item.clipID { Task { try await pending?.finish(clip) } }
    }

    func retry(_ item: QueueItem) {
        guard !finishing, item.failure != nil, items.contains(where: { $0.id == item.id }) else { return }
        items.removeAll { $0.id == item.id }
        item.failure = nil
        item.stage = "Queued"
        items.append(item)
        schedule()
    }

    private var inFlight: Set<UUID> = []

    private func updatePositions() {
        let pending = items.filter { $0.failure == nil }
        for (index, item) in pending.enumerated() where index > 0 && !inFlight.contains(item.id) {
            item.stage = index == 1 ? "Queued · next" : "Queued · \(index + 1)"
        }
    }

    // Don't hold a short take behind a large upload. File size is a cheap
    // preflight only.
    private nonisolated static func smallFile(_ url: URL) async -> Bool {
        guard let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return false }
        return size <= 2 * 1024 * 1024
    }

    private func nextGroup() async -> [QueueItem] {
        let limit = service is any BatchRecordingService ? 3 : 1
        let candidates = Array(items.lazy.filter { $0.failure == nil }.prefix(limit))
        guard candidates.count > 1 else { return candidates }
        for (index, item) in candidates.enumerated() {
            let small: Bool
            switch item.work {
            case .file(let url): small = await Self.smallFile(url)
            case .clipboard(let audio): small = audio.byteCount <= 2 * 1024 * 1024
            case .imported: small = true
            case .submitted: small = false // Resume polling before further uploads.
            }
            if !small { return Array(candidates.prefix(max(1, index))) }
        }
        return candidates
    }

    private func schedule() {
        updatePositions()
        guard !busy, items.contains(where: { $0.failure == nil }) else { return }
        busy = true
        drain = Task {
            while !Task.isCancelled {
                // Snapshot only work already waiting. Never hold a single drop for a timer.
                let group = await nextGroup()
                guard !group.isEmpty else { break }
                inFlight = Set(group.map(\.id))
                await process(group)
                inFlight.removeAll()
                updatePositions()
            }
            busy = false
        }
    }

    private func process(_ group: [QueueItem]) async {
        var waiting: [QueueItem] = []
        var clips: Set<String> = []
        for item in group {
            if Task.isCancelled { return }
            do {
                let clip = try await prepare(item)
                // A renamed byte copy shares the same publication and marker.
                if clips.insert(clip).inserted {
                    waiting.append(item)
                } else {
                    items.removeAll { $0 === item }
                }
            } catch {
                if Task.isCancelled { return }
                fail(item, error)
            }
        }
        let fresh = waiting.filter { if case .imported = $0.work { true } else { false } }
        let ids = fresh.compactMap(\.clipID)
        // Single-job clients or a rejected member fall back to independent submits.
        if ids.count > 1, let batch = service as? any BatchRecordingService,
           !Task.isCancelled, let tickets = try? await batch.submitBatch(ids), tickets.count == ids.count {
            for (item, ticket) in zip(fresh, tickets) {
                if let id = item.clipID { item.work = .submitted(clip: id, ticket: ticket) }
            }
        }
        var replaced: Set<UUID> = []
        var changed = waiting.count < group.count
        repeat {
            var running: [QueueItem] = []
            for item in waiting {
                if Task.isCancelled { return }
                do {
                    if try await poll(item, replaced: &replaced) {
                        if let clip = item.clipID { try await pending?.finish(clip) }
                        items.removeAll { $0 === item }
                    } else {
                        running.append(item)
                    }
                } catch {
                    if Task.isCancelled { return }
                    fail(item, error)
                }
            }
            // Publish hits promptly, with one refresh per completion wave.
            if changed || running.count < waiting.count {
                updatePositions()
                if !visible { unread = true }
                await reload()
                changed = false
            }
            waiting = running
            if !waiting.isEmpty { try? await Task.sleep(for: .milliseconds(400)) }
        } while !waiting.isEmpty && !Task.isCancelled
    }

    private func fail(_ item: QueueItem, _ error: Error) {
        item.failure = error.localizedDescription
        item.stage = "Failed"
    }

    private func prepare(_ item: QueueItem) async throws -> String {
        switch item.work {
        case .file(let url):
            item.stage = "Importing"
            item.work = .imported(try await service.upload(url))
        case .clipboard(let recording):
            item.stage = "Importing"
            item.work = .imported(try await recording.upload(to: service))
        case .imported, .submitted:
            break
        }
        guard let clip = item.clipID else { throw ServiceError(message: "Import failed.") }
        if reusedID == clip { reusedID = nil }
        items.removeAll { $0.clipID == clip && $0.failure != nil }
        item.stage = "Queued"
        // Persist clip identity before submitting a job.
        // On relaunch the scheduler resumes unfinished work by clip.
        try await pending?.begin(clip)
        return clip
    }

    private func poll(_ item: QueueItem, replaced: inout Set<UUID>) async throws -> Bool {
        guard let clip = item.clipID else { throw ServiceError(message: "Import failed.") }
        while true {
            try Task.checkCancellation()
            guard case .submitted(_, let ticket) = item.work else {
                item.work = .submitted(clip: clip, ticket: try await service.submit(clip))
                continue
            }
            let job: Job
            do {
                job = try await service.progress(ticket)
            } catch is JobUnavailable {
                item.work = .imported(clip)
                guard replaced.insert(item.id).inserted else { throw JobUnavailable() }
                continue
            }
            switch job.status {
            case .running:
                item.stage = job.stage.capitalized
                return false
            case .done:
                guard job.results["kasper"] != nil else {
                    item.work = .imported(clip)
                    throw ServiceError(message: "Missing Kasper result.")
                }
                reusedID = job.cached?["kasper"] == true ? clip : nil
                return true
            case .error:
                item.work = .imported(clip)
                try await pending?.finish(clip)
                throw ServiceError(message: job.message)
            }
        }
    }
}
