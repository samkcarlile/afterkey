import SwiftUI

struct RollNote: Codable, Sendable, Equatable {
    let pitch: Int
    let start: Double
    let end: Double
}

struct RollTime {
    let duration: Double
    let width: CGFloat

    func x(at seconds: Double) -> CGFloat {
        guard duration > 0, width > 0 else { return 0 }
        return min(max(seconds / duration, 0), 1) * width
    }

    func seconds(at x: CGFloat) -> Double {
        guard duration > 0, width > 0 else { return 0 }
        return min(max(x / width, 0), 1) * duration
    }
}

struct RollLayout {
    let time: RollTime
    private let highest: Int
    private let step: CGFloat
    private let inset: CGFloat
    private let pixel: CGFloat

    init(notes: [RollNote], duration: Double, size: CGSize, scale: CGFloat) {
        time = RollTime(duration: duration, width: size.width)
        pixel = 1 / scale
        // Fit the entire take once, with at least two octaves and room above and below.
        let bounds = notes.reduce((low: 128, high: -1)) { range, note in
            guard (0...127).contains(note.pitch) else { return range }
            return (min(range.low, note.pitch), max(range.high, note.pitch))
        }
        let span = max(24, bounds.high - bounds.low + 3)
        highest = (bounds.low + bounds.high + span) / 2
        // Keep extreme pitches clear of the rounded corners.
        inset = min(7, size.height / 4)
        step = (size.height - 2 * inset) / CGFloat(span)
    }

    func rect(for note: RollNote) -> CGRect? {
        guard (0...127).contains(note.pitch), note.end > 0,
              note.start < time.duration, note.end > note.start else { return nil }
        let left = min(time.x(at: note.start), max(0, time.width - pixel))
        let center = inset + (CGFloat(highest - note.pitch) + 0.5) * step
        let height = max(pixel, step * 0.84)
        return CGRect(x: left, y: center - height / 2,
                      width: max(pixel, time.x(at: note.end) - left), height: height)
    }
}

// A playing seek restarts both audio nodes with a 40 ms lead time.
// Leave a little playback between previews, including on fast trackpads.
struct RollScrub {
    private var last: (time: Date, seconds: Double)?

    mutating func preview(_ seconds: Double, at time: Date) -> Bool {
        if let last, time.timeIntervalSince(last.time) < 0.08 { return false }
        last = (time, seconds)
        return true
    }

    mutating func finish(_ seconds: Double) -> Bool {
        defer { last = nil }
        return last?.seconds != seconds
    }
}

struct PianoRoll: View {
    let notes: [RollNote]
    let duration: Double
    let position: Double
    let seek: (Double) -> Void
    @Environment(\.colorSchemeContrast) private var contrast

    @GestureState private var dragX: CGFloat?
    @State private var scrub = RollScrub()

    var body: some View {
        GeometryReader { proxy in
            let time = RollTime(duration: duration, width: proxy.size.width)
            let thickness: CGFloat = contrast == .increased ? 3 : 2
            let center = min(max(dragX ?? time.x(at: position), thickness), proxy.size.width - thickness)
            NoteLayer(notes: notes, duration: duration, size: proxy.size)
                .equatable()
                .overlay(alignment: .leading) {
                    Rectangle().fill(.white).frame(width: thickness)
                        .padding(.horizontal, 1).background(.black)
                        .offset(x: center - thickness / 2 - 1)
                }
                .clipShape(.rect(cornerRadius: 7))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($dragX) { value, x, _ in x = value.location.x }
                    .onChanged { value in
                        let seconds = time.seconds(at: value.location.x)
                        if scrub.preview(seconds, at: value.time) { seek(seconds) }
                    }
                    .onEnded { value in
                        let seconds = time.seconds(at: value.location.x)
                        if scrub.finish(seconds) { seek(seconds) }
                    })
        }
        .help("Click or drag to seek. Use Left or Right Arrow to seek one second, Shift for five.")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Piano roll, playback position")
        .accessibilityValue("\(elapsed(position)) of \(elapsed(duration))")
        .accessibilityHint("Adjust in one-second steps.")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: seek(min(duration, position + 1))
            case .decrement: seek(max(0, position - 1))
            @unknown default: break
            }
        }
    }

    private func elapsed(_ seconds: Double) -> String {
        Duration.seconds(seconds.rounded(.down)).formatted(.units(allowed: [.minutes, .seconds], width: .wide))
    }
}

// Render once off the main actor. Scrolling and playback only composite a
// small template image, and appearance changes can retint it in place.
struct RollRaster: Equatable, Sendable {
    let notes: [RollNote]
    let duration: Double
    let size: CGSize
    let scale: CGFloat

    func render() async -> CGImage? {
        guard size.width > 0, size.height > 0, scale > 0, !Task.isCancelled,
              let context = CGContext(data: nil, width: Int(ceil(size.width * scale)),
                  height: Int(ceil(size.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.translateBy(x: 0, y: CGFloat(context.height))
        context.scaleBy(x: scale, y: -scale)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        let layout = RollLayout(notes: notes, duration: duration, size: size, scale: scale)
        for note in notes {
            if Task.isCancelled { return nil }
            if let rect = layout.rect(for: note) { context.fill(rect) }
        }
        return context.makeImage()
    }
}

struct NoteLayer: View, Equatable {
    let notes: [RollNote]
    let duration: Double
    let size: CGSize
    @Environment(\.displayScale) private var scale
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var bitmap: CGImage?

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.size == rhs.size && lhs.duration == rhs.duration && lhs.notes == rhs.notes
    }

    var body: some View {
        let raster = RollRaster(notes: notes, duration: duration, size: size, scale: scale)
        Color(nsColor: .textBackgroundColor)
            .overlay {
                if let bitmap {
                    Image(decorative: bitmap, scale: scale)
                        .renderingMode(.template).resizable()
                        .foregroundStyle(contrast == .increased ? Color.primary : Color.accentColor)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 7).strokeBorder(.primary.opacity(contrast == .increased ? 1 : 0.15))
            }
            .task(id: raster) {
                let image = await raster.render()
                if !Task.isCancelled { bitmap = image }
            }
    }
}
