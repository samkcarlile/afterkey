import AppKit
import Observation

struct Take: Equatable, Sendable {
    let clip: String
    let result: String
    let duration: Double

    init?(_ row: Recent) {
        guard let kasper = row.kasper, kasper.audioAvailable, kasper.noteCount > 0,
              row.duration.isFinite, row.duration > 0 else { return nil }
        clip = row.id
        result = kasper.id
        duration = row.duration
    }
}

extension Client {
    // URLSession streams WAVs to temporary files. Open them before unlinking so
    // playback can read ahead without keeping a second collection on disk.
    func audition(_ take: Take, offline: Bool) async throws -> ([RollNote], Playback) {
        struct Clip: Decodable {
            struct Result: Decodable {
                let id: String
                let model: String
                let notes: [RollNote]
            }
            let id: String
            let results: [Result]
        }
        try await verify()
        let path = "clips/\(take.clip)"
        let clip: Clip = try await request(path)
        guard clip.id == take.clip,
              let result = clip.results.first(where: { $0.id == take.result && $0.model == "kasper" })
        else { throw ServiceError(message: "Recording changed. Refresh Recent.") }

        func download(_ source: String) async throws -> URL {
            try Task.checkCancellation()
            let (file, response) = try await session.download(from: base.appending(path: "\(path)/audio/\(source)"))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                try? FileManager.default.removeItem(at: file)
                throw ServiceError(message: "Audio unavailable. Refresh Recent.")
            }
            return file
        }
        let original = try await download("original")
        defer { try? FileManager.default.removeItem(at: original) }
        let midi = try await download(take.result)
        defer { try? FileManager.default.removeItem(at: midi) }
        try Task.checkCancellation()
        let player = try await Playback(original: original, midi: midi, offline: offline)
        return (result.notes.filter { (0...127).contains($0.pitch) }, player)
    }
}

@MainActor @Observable
final class Audition {
    private let client: Client
    private let offline: Bool
    private var loading: Task<Void, Never>?
    private(set) var take: Take?
    private(set) var player: Playback?
    private(set) var notes: [RollNote] = []
    private(set) var midi = false
    private(set) var failure: String?
    private(set) var position = 0.0
    private(set) var playing = false
    private var clock: Task<Void, Never>?

    init(client: Client, offline: Bool = false) {
        self.client = client
        self.offline = offline
    }

    func expand(_ next: Take?) {
        hide()
        if take != next {
            position = 0
            midi = false
        }
        take = next
        failure = nil
        guard let next else { return }
        loading = Task {
            do {
                let (notes, player) = try await client.audition(next, offline: offline)
                guard !Task.isCancelled else { player.stop(); return }
                self.player = player
                self.notes = notes
                player.selectMIDI(midi)
                seek(position)
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    func hide() {
        loading?.cancel()
        loading = nil
        pause()
        player?.stop()
        player = nil
        notes = []
    }

    func pause() {
        clock?.cancel()
        clock = nil
        player?.pause()
        playing = false
        if let player { position = player.position }
    }

    func toggle() {
        guard let player else { return }
        if playing { pause(); return }
        do {
            try player.play()
            playing = true
            clock = Task { [weak self] in
                while !Task.isCancelled, let self {
                    self.position = player.position
                    self.playing = player.isPlaying
                    if !self.playing { break }
                    try? await Task.sleep(for: .milliseconds(33))
                }
            }
        } catch { fail(error) }
    }

    func select(_ enabled: Bool) {
        midi = enabled
        player?.selectMIDI(enabled)
    }

    func seek(_ seconds: Double) {
        guard let player, let take else { return }
        do {
            try player.seek(to: min(max(seconds, 0), take.duration))
            position = player.position
        } catch { fail(error) }
    }

    private func fail(_ error: Error) {
        hide()
        failure = error.localizedDescription
    }
}

extension Audition {
    func handle(_ event: NSEvent, flags: NSEvent.ModifierFlags) -> Bool {
        guard player != nil else { return false }
        if event.keyCode == 123 || event.keyCode == 124 {
            guard flags.isEmpty || flags == .shift else { return false }
            seek(position + (event.keyCode == 123 ? -1 : 1) * (flags == .shift ? 5 : 1))
            return true
        }
        guard flags.isEmpty else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case " ": if !event.isARepeat { toggle() }
        case "1": select(false)
        case "2": select(true)
        case "x": if !event.isARepeat { select(!midi) }
        default: return false
        }
        return true
    }
}
