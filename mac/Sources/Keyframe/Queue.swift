import Foundation
import Observation

@MainActor @Observable
final class QueueItem: Identifiable {
    let id = UUID()
    let name: String
    fileprivate let url: URL?
    fileprivate(set) var clipID: String?
    fileprivate(set) var stage = "Queued"
    fileprivate(set) var failure: String?

    fileprivate init(name: String, url: URL? = nil, clipID: String? = nil) {
        self.name = name
        self.url = url
        self.clipID = clipID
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
    private(set) var reusedID: String?
    private var visible = false
    private var revision = 0
    private(set) var recentRevision = 0

    convenience init(store: URL, port: Int = 18746) {
        self.init(service: Client(store: store, port: port))
    }

    init(service: any RecordingService, pending: Pending? = nil) {
        self.pending = pending
        self.service = service
    }

    func start() {
        busy = true
        drain = Task {
            await reload()
            do {
                for clip in try await pending?.load() ?? [] {
                    let row = recents.first { $0.id == clip }
                    if let result = row?.kasper, result.audioAvailable, !result.isHistorical {
                        do {
                            try await pending?.finish(clip)
                        } catch {
                            let item = QueueItem(name: row?.name ?? "Interrupted recording", clipID: clip)
                            item.failure = error.localizedDescription
                            items.append(item)
                        }
                    } else if !items.contains(where: { $0.clipID == clip }) {
                        // The API reconciles older clips outside the recent ten and
                        // coalesces work with any surviving job before inference.
                        items.insert(QueueItem(name: row?.name ?? "Interrupted recording", clipID: clip), at: 0)
                    }
                }
            } catch {
                self.error = "Could not restore interrupted recordings. Check the collection permissions."
            }
            busy = false
            if !Task.isCancelled { schedule() }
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
            !items.contains { $0.clipID == row.id && $0.failure == nil }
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
    }

    func refresh() {
        Task { await reload() }
    }

    private func reload() async {
        revision += 1
        let current = revision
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
        guard !finishing else { return }
        for url in urls where !items.contains(where: { $0.url == url && $0.failure == nil }) {
            // Dropping a corrected file replaces its stale failure.
            items.removeAll { $0.url == url && $0.failure != nil }
            items.append(QueueItem(name: url.lastPathComponent, url: url))
        }
        schedule()
    }

    func run(_ recent: Recent) {
        guard !finishing, !items.contains(where: { $0.clipID == recent.id && $0.failure == nil }) else { return }
        items.removeAll { $0.clipID == recent.id && $0.failure != nil }
        items.append(QueueItem(name: recent.name, clipID: recent.id))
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

    private func updatePositions() {
        let pending = items.filter { $0.failure == nil }
        for (index, item) in pending.enumerated() where index > 0 {
            item.stage = index == 1 ? "Queued · next" : "Queued · \(index + 1)"
        }
    }

    private func schedule() {
        updatePositions()
        guard !busy, items.contains(where: { $0.failure == nil }) else { return }
        busy = true
        drain = Task {
            while !Task.isCancelled, let item = items.first(where: { $0.failure == nil }) {
                do {
                    try await process(item)
                    if let clip = item.clipID { try await pending?.finish(clip) }
                    items.removeAll { $0.id == item.id }
                } catch {
                    if Task.isCancelled { break }
                    item.failure = error.localizedDescription
                    item.stage = "Failed"
                }
                updatePositions()
                if !visible { unread = true }
                await reload()
            }
            busy = false
        }
    }

    private func process(_ item: QueueItem) async throws {
        if item.clipID == nil, let url = item.url {
            item.stage = "Importing"
            item.clipID = try await service.upload(url)
        }
        guard let clip = item.clipID else { throw ServiceError(message: "Import failed.") }
        items.removeAll { $0.clipID == clip && $0.failure != nil }
        item.stage = "Queued"
        try await pending?.begin(clip)
        try Task.checkCancellation()
        let ticket = try await service.submit(clip)
        var firstPoll = true
        while true {
            try Task.checkCancellation()
            let job = try await service.progress(ticket)
            switch job.status {
            case .running:
                firstPoll = false
                item.stage = job.stage.capitalized
                try await Task.sleep(for: .milliseconds(400))
            case .done:
                guard job.results["kasper"] != nil else {
                    throw ServiceError(message: "Missing Kasper result.")
                }
                reusedID = firstPoll ? clip : nil
                return
            case .error:
                try await pending?.finish(clip)
                throw ServiceError(message: job.message)
            }
        }
    }
}
