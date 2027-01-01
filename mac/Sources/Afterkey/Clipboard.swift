import AppKit
import UniformTypeIdentifiers

extension JobQueue {
    // Read only on an explicit paste. Finder can offer multiple representations
    // of one item. Prefer the original file and import each recording once.
    func paste(_ pasteboard: NSPasteboard) {
        guard !finishing else { return }
        let files = AudioDropView.files(pasteboard)
        let recordings = (pasteboard.pasteboardItems ?? []).compactMap { item in
            item.types.contains(.fileURL) ? nil : ClipboardAudio(item)
        }
        guard !files.isEmpty || !recordings.isEmpty else {
            pasteError = "No audio found. Copy audio or an audio file and paste again."
            return
        }
        enqueue(files, recordings: recordings)
    }
}

struct ClipboardAudio: Sendable {
    let name: String
    private let data: Data
    var byteCount: Int { data.count }

    @MainActor init?(_ item: NSPasteboardItem) {
        for type in item.types {
            guard let format = UTType(type.rawValue), format.conforms(to: .audio),
                  let bytes = item.data(forType: type), !bytes.isEmpty else { continue }
            data = bytes
            name = "Pasted audio." + (format.preferredFilenameExtension ?? "audio")
            return
        }
        return nil
    }

    // Keep the snapshot for retries, but stage a file only while the local
    // service imports it. Never write large recordings on the main actor.
    func upload(to service: any RecordingService) async throws -> String {
        let manager = FileManager.default
        let folder = manager.temporaryDirectory.appending(path: UUID().uuidString)
        try manager.createDirectory(at: folder, withIntermediateDirectories: false,
                                    attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: folder) }
        let file = folder.appending(component: name)
        try data.write(to: file, options: .withoutOverwriting)
        return try await service.upload(file)
    }
}
