import AfterkeyKit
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
        case repair(Version)
        case retry(clip: String, job: String)
    }

    // Only for deduplicating drops within this session. Never persisted.
    fileprivate let url: URL?
    fileprivate var work: Work
    fileprivate var jobID: String?
    fileprivate(set) var stage = "Queued"
    fileprivate(set) var failure: String?

    var clipID: String? {
        switch work {
        case .file, .clipboard: nil
        case .imported(let clip), .retry(let clip, _): clip
        case .repair(let version): version.clip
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
    private let client: Client
    private var importer: Task<Void, Never>?
    private var observers: [String: Task<Void, Never>] = [:]
    private(set) var finishing = false
    var busy: Bool { importer != nil || !observers.isEmpty }
    private(set) var items: [QueueItem] = []
    private(set) var recents: [Recent] = []
    private(set) var unread = false
    private var recoveryError: String?
    private var loadError: String?
    var error: String? { recoveryError ?? loadError }
    private(set) var refreshing = false
    var pasteError: String?
    private(set) var reusedID: String?
    private var visible = false
    private var revision = 0
    private(set) var manualRefresh = 0
    private(set) var recentRevision = 0

    init(client: Client) { self.client = client }

    func start() {
        guard !busy, !finishing else { return }
        importer = Task {
            await reload()
            do {
                let scheduler = try await client.writer()
                for id in try await scheduler.recover() {
                    try Task.checkCancellation()
                    let job = try await scheduler.status(id)
                    let name = recents.first { $0.id == job.clip }?.name ?? "Interrupted recording"
                    let item = QueueItem(name: name, work: .imported(job.clip))
                    items.append(item)
                    observe(item, scheduler: scheduler, id: id)
                }
                recoveryError = nil
            } catch {
                recoveryError = error.localizedDescription
            }
            await submitDrops()
        }
    }

    func finish() async {
        finishing = true
        await importer?.value
        for task in observers.values { await task.value }
    }

    /// Stop observing on explicit Quit Now. The SDK owns durable jobs.
    func stopWaiting() {
        guard finishing else { return }
        importer?.cancel()
        for task in observers.values { task.cancel() }
    }

    var visibleRecents: [Recent] {
        recents.filter { row in
            row.result != nil || !items.contains { $0.clipID == row.id && $0.failure == nil }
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
        if recoveryError != nil && !busy {
            start()
            return
        }
        Task {
            await reload()
            manualRefresh += 1
        }
    }

    private func reload() async {
        revision += 1
        let current = revision
        refreshing = true
        defer { if current == revision { refreshing = false } }
        do {
            let rows = try await client.recents()
            guard current == revision else { return }
            recents = rows
            recentRevision = current
            loadError = nil
        } catch {
            guard current == revision else { return }
            loadError = error.localizedDescription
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

    func run(_ recent: Recent) { schedule(recent, work: .imported(recent.id)) }

    func repair(_ recent: Recent) {
        guard let version = recent.version else { return }
        schedule(recent, work: .repair(version))
    }

    private func schedule(_ recent: Recent, work: QueueItem.Work) {
        guard !finishing, !items.contains(where: { $0.clipID == recent.id && $0.failure == nil }) else { return }
        if reusedID == recent.id { reusedID = nil }
        items.removeAll { $0.clipID == recent.id && $0.failure != nil }
        items.append(QueueItem(name: recent.name, work: work))
        schedule()
    }

    func dismiss(_ item: QueueItem) {
        guard item.failure != nil else { return }
        items.removeAll { $0.id == item.id }
    }

    func retry(_ item: QueueItem) {
        guard !finishing, item.failure != nil, items.contains(where: { $0.id == item.id }) else { return }
        items.removeAll { $0.id == item.id }
        item.failure = nil
        item.jobID = nil
        item.stage = "Queued"
        items.append(item)
        schedule()
    }

    private func schedule() {
        for (index, item) in items.filter({ $0.failure == nil }).enumerated()
            where index > 0 && item.stage == "Queued" {
            item.stage = index == 1 ? "Queued · next" : "Queued · \(index + 1)"
        }
        guard importer == nil else { return }
        importer = Task { await submitDrops() }
    }

    // Import in drop order, observing each submission immediately. The SDK
    // serializes inference and coalesces matching recordings.
    private func submitDrops() async {
        defer { importer = nil }
        while !Task.isCancelled,
              let item = items.first(where: { $0.failure == nil && $0.jobID == nil }) {
            do {
                let scheduler = try await client.writer()
                switch item.work {
                case .file(let url):
                    item.stage = "Importing"
                    item.work = .imported(try await client.ingest(url))
                case .clipboard(let audio):
                    item.stage = "Importing"
                    item.work = .imported(try await audio.ingest(to: client))
                case .imported, .repair, .retry: break
                }
                guard let clip = item.clipID else { throw LibraryError("Import failed.") }
                if reusedID == clip { reusedID = nil }
                items.removeAll { $0.clipID == clip && $0.failure != nil }
                let id: String
                switch item.work {
                case .repair(let version): id = try await scheduler.repair(version)
                case .retry(_, let job): id = try await scheduler.retry(job)
                default: id = try await scheduler.submit(clip)
                }
                if !Task.isCancelled { observe(item, scheduler: scheduler, id: id) }
            } catch {
                item.failure = error.localizedDescription
                if !visible { unread = true }
            }
        }
    }

    private func observe(_ item: QueueItem, scheduler: Scheduler, id: String) {
        guard observers[id] == nil else {
            items.removeAll { $0 === item }
            return
        }
        item.jobID = id
        observers[id] = Task {
            defer { observers[id] = nil }
            do {
                for await job in try await scheduler.updates(id) {
                    try Task.checkCancellation()
                    switch job.stage {
                    case .queued: item.stage = "Queued"
                    case .transcribing: item.stage = "Transcribing \(Int(job.progress * 100))%"
                    case .rendering: item.stage = "Rendering"
                    case .done:
                        if let warning = job.message {
                            item.work = .retry(clip: job.clip, job: job.id)
                            item.failure = warning
                        } else {
                            reusedID = job.reused ? job.clip : nil
                            items.removeAll { $0 === item }
                        }
                    case .cancelled, .failed:
                        item.work = .retry(clip: job.clip, job: job.id)
                        item.failure = job.message ?? job.stage.rawValue.capitalized
                    }
                }
            } catch {
                item.failure = error.localizedDescription
            }
            guard !Task.isCancelled else { return }
            if !visible { unread = true }
            await reload()
        }
    }
}
