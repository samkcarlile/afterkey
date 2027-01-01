import AppKit
import Testing
@testable import Afterkey

@MainActor @Test
func statusGlyphUsesStaticTemplatesWhenIdleOrMotionIsReduced() throws {
    let idle = StatusGlyph.frames(busy: false, reduceMotion: false)
    let still = StatusGlyph.frames(busy: true, reduceMotion: true)
    let pulse = StatusGlyph.frames(busy: true, reduceMotion: false)
    #expect(idle.count == 1)
    #expect(still.count == 1)
    #expect(pulse.count == 3)
    let finished = StatusGlyph.frames(busy: false, completed: true, reduceMotion: false)
    #expect(finished.count == 1)
    #expect(StatusGlyph.frames(busy: true, completed: true, reduceMotion: true)[0] === still[0])
    let frames = idle + still + pulse + finished
    for frame in frames {
        #expect(frame.isTemplate)
        #expect(frame.size == NSSize(width: 24, height: 18))
    }
    let drawings = try frames.map { try #require($0.tiffRepresentation) }
    #expect(Set(drawings).count == frames.count)
}

@MainActor @Test
func completionDotUsesTheCurrentAccentAndClears() throws {
    let view = AudioDropView(frame: NSRect(x: 0, y: 0, width: 25, height: 22))
    func sample() throws -> NSColor {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 25, pixelsHigh: 22,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        view.draw(view.bounds)
        return try #require(bitmap.colorAt(x: 21, y: 15))
    }

    view.showsCompletion = true
    view.accent = .red
    #expect(try sample().redComponent > 0.9)
    view.accent = .blue
    #expect(try sample().blueComponent > 0.9)
    view.showsCompletion = false
    #expect(try sample().alphaComponent == 0)
}

@MainActor @Test
func menuDropOverlayForwardsEdgeClicksAndStillAcceptsFiles() throws {
    final class Button: NSButton {
        var events: [NSEvent.EventType] = []
        override func mouseDown(with event: NSEvent) { events.append(event.type) }
        override func mouseUp(with event: NSEvent) { events.append(event.type) }
    }
    let button = Button(frame: NSRect(x: 0, y: 0, width: 25, height: 22))
    let overlay = AudioDropView(frame: button.bounds)
    button.addSubview(overlay)
    overlay.clickButton = button
    var panelClicks = 0
    overlay.onClick = { panelClicks += 1 }
    func click(at y: CGFloat) throws {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try #require(NSEvent.mouseEvent(
                with: type, location: NSPoint(x: button.bounds.midX, y: y), modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { overlay.mouseDown(with: event) }
            else { overlay.mouseUp(with: event) }
        }
    }
    try click(at: button.bounds.maxY)
    try click(at: button.bounds.midY)
    #expect(button.events == [.leftMouseDown, .leftMouseUp, .leftMouseDown, .leftMouseUp])
    #expect(panelClicks == 0)
    #expect(overlay.registeredDraggedTypes.contains(.fileURL))
    overlay.clickButton = nil
    try click(at: button.bounds.midY)
    #expect(panelClicks == 1)
}
