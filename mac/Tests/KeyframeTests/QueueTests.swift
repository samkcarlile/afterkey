import Foundation
import Testing
@testable import Keyframe

private actor TestService: RecordingService {
    private(set) var calls: [String] = []
    private var failRender = true
    private var processing = true

    func recents() -> [Recent] {
        [Recent(id: "good", name: "good", duration: 6, results: [
            "kasper": RecordingResult(id: "result", noteCount: 0, audioAvailable: true)
        ])]
    }

    func upload(_ url: URL) throws -> String {
        let name = url.lastPathComponent
        calls.append("upload \(name)")
        if name == "bad" { throw ServiceError(message: "Unable to decode audio") }
        return name
    }

    func submit(_ clip: String) -> String {
        calls.append("submit \(clip)")
        return clip
    }

    func progress(_ job: String) throws -> Job {
        calls.append("poll \(job)")
        if calls.filter({ $0 == "poll \(job)" }).count == 1 {
            if job == "interrupted" { throw URLError(.networkConnectionLost) }
            if job == "expired" { throw JobUnavailable() }
        }
        if job == "repair", failRender {
            failRender = false
            return Job(status: .error, stage: "error", message: "MIDI available", results: ["kasper": "result"])
        }
        if job == "slow", processing {
            processing = false
            return Job(status: .running, stage: "processing", message: "Processing", results: [:])
        }
        return Job(status: .done, stage: "done", message: "Ready", results: ["kasper": "result"],
                   cached: job == "new" ? nil : ["kasper": job == "good" || job == "slow"])
    }
}

@MainActor
private func waitUntil(_ condition: () -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(5)
    while !condition() {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(5))
    }
}

@MainActor @Test
func batchSkipsDuplicateAndContinuesPastBadInput() async throws {
    let service = TestService()
    let queue = JobQueue(service: service)
    let good = URL(filePath: "/good")
    queue.enqueue([URL(filePath: "/bad"), good, good])
    #expect(queue.items.map(\.stage) == ["Queued", "Queued · next"])
    try await waitUntil { !queue.busy }
    #expect(await service.calls == ["upload bad", "upload good", "submit good", "poll good"])
    #expect(queue.items.map(\.failure) == ["Unable to decode audio"])
    #expect(queue.recents.first?.kasper?.noteCount == 0)
    #expect(queue.reusedID == "good")
    #expect(queue.unread)
    queue.run(try #require(queue.recents.first))
    #expect(queue.reusedID == nil)
    try await waitUntil { !queue.busy }
    queue.opened()
    #expect(!queue.unread)
    queue.dismiss(try #require(queue.items.first))
    #expect(queue.items.isEmpty)
}

@MainActor @Test
func retryUsesImportedClip() async throws {
    let service = TestService()
    let queue = JobQueue(service: service)
    queue.enqueue([URL(filePath: "/repair")])
    try await waitUntil { !queue.busy }
    let failed = try #require(queue.items.first)
    #expect(failed.failure == "MIDI available")
    queue.retry(failed)
    try await waitUntil { !queue.busy }
    #expect(queue.items.isEmpty)
    #expect(await service.calls == [
        "upload repair", "submit repair", "poll repair", "submit repair", "poll repair"
    ])
}

@MainActor @Test
func redropReplacesPreviousFailure() async throws {
    let service = TestService()
    let queue = JobQueue(service: service)
    let url = URL(filePath: "/repair")
    queue.enqueue([url])
    try await waitUntil { !queue.busy }
    #expect(queue.items.first?.failure == "MIDI available")
    queue.enqueue([url])
    #expect(queue.items.count == 1)
    try await waitUntil { !queue.busy }
    #expect(queue.items.isEmpty)
}

@MainActor @Test
func recentRunsWithoutUploadAcrossDismissal() async throws {
    let service = TestService()
    let queue = JobQueue(service: service)
    let recent = Recent(id: "slow", name: "Slow", duration: 6, results: [:])
    queue.opened()
    queue.run(recent)
    queue.run(recent)
    try await waitUntil { queue.items.first?.stage == "Processing" }
    queue.closed()
    try await waitUntil { !queue.busy }
    #expect(await service.calls == ["submit slow", "poll slow", "poll slow"])
    #expect(queue.unread)
    #expect(queue.reusedID == "slow")
}

@MainActor @Test
func stopWaitingPreservesSubmittedJobMarker() async throws {
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let pending = Pending(store: store)
    let queue = JobQueue(service: TestService(), pending: pending)
    queue.enqueue([URL(filePath: "/slow"), URL(filePath: "/later")])
    let finishing = Task { await queue.finish() }
    try await waitUntil { queue.finishing && queue.items.first?.stage == "Processing" }
    queue.stopWaiting()
    await finishing.value
    #expect(!queue.busy)
    #expect(try await pending.load() == ["slow"])
    #expect(queue.items.last?.clipID == nil)
}

@MainActor @Test
func fastCompletionWithoutEvidenceDoesNotClaimReuse() async throws {
    let queue = JobQueue(service: TestService())
    queue.enqueue([URL(filePath: "/new")])
    await queue.finish()
    #expect(queue.items.isEmpty)
    #expect(queue.reusedID == nil)
}

@MainActor @Test
func interruptedPollingResumesTheSameTicketAndHandlesExpiredServiceJobs() async throws {
    let service = TestService()
    let queue = JobQueue(service: service)
    queue.enqueue([URL(filePath: "/interrupted")])
    try await waitUntil { !queue.busy }
    let failed = try #require(queue.items.first)
    queue.retry(failed)
    try await waitUntil { !queue.busy }
    #expect(queue.items.isEmpty)
    #expect(await service.calls == ["upload interrupted", "submit interrupted", "poll interrupted", "poll interrupted"])
    queue.enqueue([URL(filePath: "/expired")])
    await queue.finish()
    #expect(queue.items.isEmpty)
    #expect(await service.calls.suffix(5) == ["upload expired", "submit expired", "poll expired", "submit expired", "poll expired"])
}

private actor BatchService: BatchRecordingService {
    let single = TestService()
    var batches: [[String]] = []
    var loads = 0
    func recents() async -> [Recent] {
        loads += 1
        return await single.recents()
    }
    func upload(_ url: URL) async throws -> String { try await single.upload(url) }
    func submit(_ clip: String) async -> String { await single.submit(clip) }
    func submitBatch(_ clips: [String]) throws -> [String] {
        batches.append(clips)
        if clips.contains("legacy") { throw URLError(.badServerResponse) }
        return clips
    }
    func progress(_ job: String) async throws -> Job { try await single.progress(job) }
}

@MainActor @Test
func orderedBatchesRecoverIndependentTicketsAndCoalesceRefreshes() async throws {
    let service = BatchService()
    let queue = JobQueue(service: service)
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: root) }
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    let urls = ["good", "expired", "good", "interrupted", "legacy", "new", "large"].map { root.appending(path: $0) }
    for url in urls { try Data(count: url.lastPathComponent == "large" ? 3_000_000 : 1).write(to: url) }
    queue.enqueue(urls)
    try await waitUntil { !queue.busy }
    #expect(await service.batches == [["good", "expired", "interrupted"], ["legacy", "new"]])
    #expect(await service.loads == 3)
    let failed = try #require(queue.items.first)
    #expect(failed.clipID == "interrupted")
    queue.retry(failed)
    await queue.finish()
    #expect(queue.items.isEmpty)
    let calls = await service.single.calls
    #expect(calls.filter { $0.hasPrefix("submit") } == ["submit expired", "submit legacy", "submit new", "submit large"])
    #expect(calls.filter { $0 == "poll interrupted" }.count == 2)
}

@MainActor @Test
func interruptedBatchKeepsOnlyUnfinishedMarkers() async throws {
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: store) }
    let service = BatchService()
    let pending = Pending(store: store)
    let queue = JobQueue(service: service, pending: pending)
    try FileManager.default.createDirectory(at: store, withIntermediateDirectories: false)
    let urls = ["slow", "good", "bad"].map { store.appending(path: $0) }
    for url in urls { try Data([0]).write(to: url) }
    queue.enqueue(urls)
    let finish = Task { await queue.finish() }
    try await waitUntil { queue.finishing && queue.recents.count == 1 }
    #expect(queue.items.last?.failure == "Unable to decode audio")
    #expect(queue.visibleRecents.first?.id == "good")
    queue.stopWaiting()
    await finish.value
    #expect(try await pending.load() == ["slow"])
    let restarted = JobQueue(service: service, pending: pending)
    restarted.start()
    await restarted.finish()
    #expect(try await pending.load().isEmpty)
    #expect(restarted.items.isEmpty)
}
