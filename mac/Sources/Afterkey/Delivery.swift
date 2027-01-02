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
        if let pinned, pinned.id == row.id { return pinned }
        return row
    }

    private var saving = false
    init(client: Client, exports: MIDIExport) {
        self.client = client
        self.exports = exports
    }

    func selected(in rows: [Recent]) -> Recent? {
        if let selection { return rows.first { $0.id == selection && $0.kasper != nil }.map(displayed) }
        return rows.first { $0.kasper != nil }
    }

    func moveSelection(by step: Int, in rows: [Recent]) {
        let ready = rows.filter { $0.kasper != nil }
        guard !ready.isEmpty else { return }
        let current = ready.firstIndex { $0.id == selection } ?? 0
        select(ready[min(max(current + step, 0), ready.count - 1)])
    }

    func prepare(_ row: Recent) async throws -> PreparedMIDI {
        guard let result = row.kasper else { throw ServiceError(message: "Transcribe this recording first.") }
        let data = try await client.midi(clip: row.id, result: result.id)
        try Task.checkCancellation()
        let file = try await exports.prepare(clipID: row.id, resultID: result.id, name: row.name, data: data)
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
