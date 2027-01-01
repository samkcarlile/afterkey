import AppKit
import SwiftUI

struct MIDIDrag: NSViewRepresentable {
    let file: PreparedMIDI
    let beforeDrag: () -> Void
    let onMissing: () -> Void

    func makeNSView(context: Context) -> MIDIHandle {
        MIDIHandle(frame: .zero)
    }

    func updateNSView(_ view: MIDIHandle, context: Context) {
        view.file = file
        view.beforeDrag = beforeDrag
        view.onMissing = onMissing
        view.toolTip = "Drag \(file.url.lastPathComponent) to Finder or your DAW"
        view.setAccessibilityElement(true)
        view.setAccessibilityRole(.handle)
        view.setAccessibilityLabel("Drag \(file.url.lastPathComponent)")
        view.setAccessibilityHelp("Use the recording menu to save a copy with the keyboard.")
    }
}

final class MIDIHandle: NSView, NSDraggingSource {
    var file: PreparedMIDI?
    var beforeDrag: (() -> Void)?
    var onMissing: (() -> Void)?
    private var pressedURL: URL?

    override var intrinsicContentSize: NSSize { NSSize(width: 74, height: 28) }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        let shape = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        shape.fill()
        NSColor.separatorColor.setStroke()
        shape.stroke()

        let title = NSAttributedString(string: "MIDI", attributes: [
            .font: NSFont.systemFont(ofSize: 12, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ])
        title.draw(at: NSPoint(x: bounds.midX - 25, y: bounds.midY - title.size().height / 2))
        NSColor.secondaryLabelColor.setFill()
        for x in [16.0, 21.0] {
            for y in [-5.0, 0, 5] {
                NSBezierPath(ovalIn: NSRect(x: bounds.midX + x, y: bounds.midY + y - 1.25,
                                           width: 2.5, height: 2.5)).fill()
            }
        }
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .openHand) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { pressedURL = file?.url }
    override func mouseUp(with event: NSEvent) { pressedURL = nil }

    override func mouseDragged(with event: NSEvent) {
        guard let pressedURL else { return }
        self.pressedURL = nil
        guard pressedURL == file?.url, let item = draggingItem() else { return }
        let point = convert(event.locationInWindow, from: nil)
        let frame = NSRect(x: point.x - 16, y: point.y - 16, width: 32, height: 32)
        item.setDraggingFrame(frame, contents: NSWorkspace.shared.icon(forFile: pressedURL.path))
        beforeDrag?()
        beginDraggingSession(with: [item], event: event, source: self)
    }

    func draggingItem() -> NSDraggingItem? {
        guard let file, let url = try? file.currentURL() else {
            onMissing?()
            return nil
        }
        return NSDraggingItem(pasteboardWriter: url as NSURL)
    }

    static func operations(for context: NSDraggingContext) -> NSDragOperation {
        context == .outsideApplication ? .copy : []
    }

    func draggingSession(_ session: NSDraggingSession,
                         sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        Self.operations(for: context)
    }
}
