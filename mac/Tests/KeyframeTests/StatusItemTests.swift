import AppKit
import Testing
@testable import Keyframe

@MainActor @Test
func statusGlyphUsesStaticTemplatesWhenIdleOrMotionIsReduced() throws {
    let idle = StatusGlyph.frames(busy: false, reduceMotion: false)
    let still = StatusGlyph.frames(busy: true, reduceMotion: true)
    let pulse = StatusGlyph.frames(busy: true, reduceMotion: false)
    #expect(idle.count == 1)
    #expect(still.count == 1)
    #expect(pulse.count == 3)
    let frames = idle + still + pulse
    for frame in frames {
        #expect(frame.isTemplate)
        #expect(frame.size == NSSize(width: 24, height: 18))
    }
    let drawings = try frames.map { try #require($0.tiffRepresentation) }
    #expect(Set(drawings).count == frames.count)
}

@MainActor @Test
func completionDotUsesTheCurrentAccentAndClears() throws {
    let view = AudioDropView(frame: NSRect(x: 0, y: 0, width: 32, height: 22))
    func sample() throws -> NSColor {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 22,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
        view.draw(view.bounds)
        return try #require(bitmap.colorAt(x: 24, y: 16))
    }

    view.showsCompletion = true
    view.accent = .red
    #expect(try sample().redComponent > 0.9)
    view.accent = .blue
    #expect(try sample().blueComponent > 0.9)
    view.showsCompletion = false
    #expect(try sample().alphaComponent == 0)
}
