import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class StatusItem: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: 32)
    var button: NSStatusBarButton { item.button! }
    private let onClick: () -> Void

    init(onDrop: @escaping ([URL]) -> Void, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init()
        button.target = self
        button.action = #selector(toggle)
        button.setAccessibilityLabel("Keyframe")
        // The status window stays alive when the popover is closed. A drop
        // here forwards URLs without activating the app or opening a window.
        let target = AudioDropView(frame: button.bounds)
        target.autoresizingMask = [.width, .height]
        target.onDrop = onDrop
        target.onClick = onClick
        button.addSubview(target)
        update(busy: false, completed: false)
    }

    func stopAcceptingDrops() {
        button.isEnabled = false
        for case let target as AudioDropView in button.subviews {
            target.unregisterDraggedTypes()
            target.onDrop = nil
        }
    }

    @objc private func toggle() { onClick() }

    func update(busy: Bool, completed: Bool) {
        let state = busy ? "Processing" : completed ? "Queue finished" : "Drop audio here"
        button.toolTip = "Keyframe — \(state)"
        button.setAccessibilityValue(state)
        let image = NSImage(size: NSSize(width: 24, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            for (x, y, width) in [(1, 3, 8), (7, 8, 9), (12, 13, 9)] {
                let rect = NSRect(x: x, y: y, width: width, height: 3)
                NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            }
            if busy {
                for x in [14, 18, 22] {
                    NSBezierPath(ovalIn: NSRect(x: x, y: 3, width: 2, height: 2)).fill()
                }
            } else if completed {
                NSBezierPath(ovalIn: NSRect(x: 18, y: 1, width: 5, height: 5)).fill()
            }
            return true
        }
        image.isTemplate = true
        button.image = image
    }
}

struct FileDropTarget: NSViewRepresentable {
    let onDrop: ([URL]) -> Void
    let onClick: () -> Void

    func makeNSView(context: Context) -> AudioDropView { AudioDropView(frame: .zero) }

    func updateNSView(_ view: AudioDropView, context: Context) {
        view.onDrop = onDrop
        view.onClick = onClick
    }
}

final class AudioDropView: NSView {
    var onDrop: (([URL]) -> Void)?
    var onClick: (() -> Void)?
    private var highlighted = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { highlighted = true }
    override func mouseUp(with event: NSEvent) {
        highlighted = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard highlighted else { return }
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        NSColor.controlAccentColor.withAlphaComponent(0.25).setFill()
        outline.fill()
        NSColor.controlAccentColor.setStroke()
        outline.lineWidth = 2
        outline.stroke()
    }

    static func files(_ pasteboard: NSPasteboard) -> [URL] {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true,
            .urlReadingContentsConformToTypes: [UTType.audio.identifier]
        ]
        return pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL] ?? []
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        highlighted = sender.draggingSourceOperationMask.contains(.copy) && !Self.files(sender.draggingPasteboard).isEmpty
        return highlighted ? .copy : []
    }

    override func draggingExited(_ sender: NSDraggingInfo?) { highlighted = false }
    override func draggingEnded(_ sender: NSDraggingInfo) { highlighted = false }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        highlighted = false
        let urls = Self.files(sender.draggingPasteboard)
        guard !urls.isEmpty else { return false }
        onDrop?(urls)
        return true
    }
}
