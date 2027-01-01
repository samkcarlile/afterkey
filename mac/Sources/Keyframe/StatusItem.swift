import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class StatusItem: NSObject {
    private let item = NSStatusBar.system.statusItem(withLength: 25)
    var button: NSStatusBarButton { item.button! }
    private let onClick: () -> Void
    private let target = AudioDropView(frame: .zero)
    private var animation: Task<Void, Never>?
    private var processing = false

    init(onDrop: @escaping ([URL]) -> Void, onClick: @escaping () -> Void) {
        self.onClick = onClick
        super.init()
        button.target = self
        button.action = #selector(toggle)
        button.sendAction(on: .leftMouseDown)
        button.setAccessibilityLabel("Keyframe")
        // The status window stays alive when the popover is closed. A drop
        // here forwards URLs without activating the app or opening a window.
        target.frame = button.bounds
        setAccent(.systemGreen)
        target.autoresizingMask = [.width, .height]
        target.onDrop = onDrop
        target.clickButton = button
        button.addSubview(target)
        NSWorkspace.shared.notificationCenter.addObserver(
            self, selector: #selector(motionChanged(_:)),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil
        )
        update(busy: false, completed: false)
    }

    func stopAcceptingDrops() {
        target.unregisterDraggedTypes()
        target.onDrop = nil
    }

    @objc private func toggle() { onClick() }

    func setAccent(_ color: NSColor) {
        target.accent = color
    }

    func update(busy: Bool, completed: Bool) {
        let state = busy ? "Processing" : completed ? "Queue finished" : "Drop audio here"
        button.toolTip = "Keyframe — \(state)"
        button.setAccessibilityValue(state)
        target.showsCompletion = !busy && completed
        if processing && busy { return }
        processing = busy
        motionChanged()
    }

    @objc private func motionChanged(_ notification: Notification? = nil) {
        animation?.cancel()
        let frames = StatusGlyph.frames(busy: processing,
                                        reduceMotion: NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        button.image = frames[0]
        guard frames.count > 1 else { return }
        animation = Task { [weak self] in
            var index = 0
            while self != nil {
                do { try await Task.sleep(for: .milliseconds(300)) } catch { return }
                index = (index + 1) % frames.count
                self?.button.image = frames[index]
            }
        }
    }
}

@MainActor
enum StatusGlyph {
    private static let idle = [image(busy: false)]
    private static let still = [image(busy: true)]
    private static let pulse = (0..<3).map { image(busy: true, active: $0) }

    static func frames(busy: Bool, reduceMotion: Bool) -> [NSImage] {
        busy ? (reduceMotion ? still : pulse) : idle
    }

    private static func image(busy: Bool, active: Int? = nil) -> NSImage {
        let image = NSImage(size: NSSize(width: 24, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            for (x, y, width) in [(2, 3, 8), (8, 8, 9), (13, 13, 9)] {
                let rect = NSRect(x: x, y: y, width: width, height: 3)
                NSBezierPath(roundedRect: rect, xRadius: 1, yRadius: 1).fill()
            }
            if busy {
                for (index, x) in [14, 18, 22].enumerated() {
                    NSColor.black.withAlphaComponent(active == nil || index == active ? 1 : 0.45).setFill()
                    NSBezierPath(ovalIn: NSRect(x: x, y: 3, width: 2, height: 2)).fill()
                }
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

struct FileDropTarget: NSViewRepresentable {
    let onDrop: ([URL]) -> Void
    let onClick: () -> Void

    func makeNSView(context: Context) -> AudioDropView { AudioDropView(frame: .zero) }

    func updateNSView(_ view: AudioDropView, context: Context) {
        view.accent = NSColor(Color(Color.accentColor.resolve(in: context.environment)))
        view.onDrop = onDrop
        view.onClick = onClick
    }
}

final class AudioDropView: NSView {
    var onDrop: (([URL]) -> Void)?
    var onClick: (() -> Void)?
    weak var clickButton: NSButton?
    var accent = NSColor.controlAccentColor { didSet { needsDisplay = true } }
    var showsCompletion = false { didSet { needsDisplay = true } }
    private var highlighted = false { didSet { needsDisplay = true } }

    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) { nil }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    // Keep the overlay in AppKit's hit testing for file drags. Let the native
    // status button track clicks, including the screen edge outside our bounds.
    override func mouseDown(with event: NSEvent) {
        if let clickButton { clickButton.mouseDown(with: event); return }
        highlighted = true
    }

    override func mouseUp(with event: NSEvent) {
        if let clickButton { clickButton.mouseUp(with: event); return }
        highlighted = false
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() }
    }

    override func draw(_ dirtyRect: NSRect) {
        // Draw separately so AppKit can still tint the template bars for the menu bar.
        if showsCompletion {
            let dot = NSBezierPath(ovalIn: NSRect(x: bounds.midX + 6, y: bounds.midY - 8, width: 5, height: 5))
            accent.setFill()
            dot.fill()
            NSColor.labelColor.withAlphaComponent(0.35).setStroke()
            dot.lineWidth = 0.5
            dot.stroke()
        }
        guard highlighted else { return }
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 6, yRadius: 6)
        accent.withAlphaComponent(0.25).setFill()
        outline.fill()
        accent.setStroke()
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
