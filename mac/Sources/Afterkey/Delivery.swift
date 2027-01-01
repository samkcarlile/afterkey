import AppKit
import Observation

@MainActor @Observable
final class Delivery {
    private let client: Client
    private let exports: MIDIExport
    var dismiss: () -> Void = {}
    var selection: String?
    private var saving = false
    init(client: Client, exports: MIDIExport) {
        self.client = client
        self.exports = exports
    }

    func selected(in rows: [Recent]) -> Recent? {
        if let selection { return rows.first { $0.id == selection && $0.kasper != nil } }
        return rows.first { $0.kasper != nil }
    }

    func moveSelection(by step: Int, in rows: [Recent]) {
        let ready = rows.filter { $0.kasper != nil }
        guard !ready.isEmpty else { return }
        let current = ready.firstIndex { $0.id == selection } ?? 0
        selection = ready[min(max(current + step, 0), ready.count - 1)].id
    }

    func prepare(_ row: Recent) async throws -> PreparedMIDI {
        guard let result = row.kasper else { throw ServiceError(message: "Transcribe this recording first.") }
        let data = try await client.deliveryBytes(clip: row.id, result: result.id)
        try Task.checkCancellation()
        let file = try await exports.prepare(clipID: row.id, resultID: result.id, name: row.name, data: data)
        try Task.checkCancellation()
        return file
    }

    func save(_ row: Recent) {
        guard !saving else { return }
        saving = true
        selection = row.id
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
        selection = row.id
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
