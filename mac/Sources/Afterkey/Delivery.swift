import AfterkeyKit
import AppKit
import Observation

@MainActor @Observable
final class Delivery {
    private let client: Client
    private let exports: MIDIExport
    var dismiss: () -> Void = {}
    private var pinned: Recent?
    var selection: String? {
        didSet { if pinned?.id != selection { pinned = nil } }
    }

    func select(_ row: Recent) {
        selection = row.id
        pinned = row
    }

    func displayed(_ row: Recent) -> Recent {
        if let pinned, pinned.id == row.id, pinned.version != row.version { return pinned }
        return row
    }

    // A repaired historical version may no longer be Recent's default.
    func refreshPinned(in rows: [Recent]) async {
        guard let version = pinned?.version,
              let row = rows.first(where: { $0.id == version.clip }), row.version != version else { return }
        let available = await client.audioAvailable(version)
        guard !Task.isCancelled, pinned?.version == version else { return }
        pinned?.result?.audioAvailable = available
    }

    private var saving = false
    init(client: Client, exports: MIDIExport) {
        self.client = client
        self.exports = exports
    }

    func selected(in rows: [Recent]) -> Recent? {
        if let selection { return rows.first { $0.id == selection && $0.result != nil }.map(displayed) }
        return rows.first { $0.result != nil }
    }

    func moveSelection(by step: Int, in rows: [Recent]) {
        let ready = rows.filter { $0.result != nil }
        guard !ready.isEmpty else { return }
        let current = ready.firstIndex { $0.id == selection } ?? 0
        let next = ready[min(max(current + step, 0), ready.count - 1)]
        if selection != next.id { select(next) }
    }

    func prepare(_ row: Recent) async throws -> PreparedMIDI {
        guard let version = row.version else { throw LibraryError("Transcribe this recording first.") }
        let data = try await client.midi(version)
        try Task.checkCancellation()
        let file = try await exports.prepare(clipID: row.id, resultID: version.result, name: row.name, data: data)
        try Task.checkCancellation()
        return file
    }

    func save(_ row: Recent) {
        guard !saving else { return }
        saving = true
        select(row)
        dismiss()
        Task {
            defer { saving = false }
            do {
                let file = try await prepare(row)
                try await exports.save(file)
            } catch { report(error) }
        }
    }

    func reveal(_ row: Recent) {
        select(row)
        Task {
            do {
                let file = try await prepare(row)
                dismiss()
                NSWorkspace.shared.activateFileViewerSelecting([try file.currentURL()])
            } catch { report(error) }
        }
    }

    private func report(_ error: Error) {
        dismiss()
        let alert = NSAlert()
        alert.messageText = "Couldn’t deliver MIDI"
        alert.informativeText = error.localizedDescription + " Refresh Recent to check availability."
        NSApp.activate()
        alert.runModal()
    }
}
