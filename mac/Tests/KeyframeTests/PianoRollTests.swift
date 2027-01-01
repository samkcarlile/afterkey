import Foundation
import Testing
@testable import Keyframe

@Test func rollSeeksAndCursorUseTheSameWholeTake() {
    let map = RollTime(duration: 135, width: 324)
    #expect(map.seconds(at: 204) == 85)
    #expect(map.x(at: 85) == 204)
    #expect(map.seconds(at: -12) == 0)
    #expect(map.seconds(at: 400) == 135)
    #expect(map.x(at: -1) == 0)
    #expect(map.x(at: 136) == 324)
    #expect(RollTime(duration: 0, width: 324).x(at: 0) == 0)
    #expect(RollTime(duration: 135, width: 0).seconds(at: 0) == 0)
}

@Test func rollFitsAllPitchesAndPreservesShortAttacks() throws {
    let low = RollNote(pitch: 21, start: -1, end: 1)
    let high = RollNote(pitch: 108, start: 119.999, end: 121)
    let repeatNote = RollNote(pitch: 21, start: 60, end: 60.001)
    let size = CGSize(width: 300, height: 84)
    for scale in [1.0, 2.0] {
        let layout = RollLayout(notes: [low, high, repeatNote], duration: 120, size: size, scale: scale)
        let first = try #require(layout.rect(for: low))
        let last = try #require(layout.rect(for: high))
        let middle = try #require(layout.rect(for: repeatNote))
        #expect(first.minX == 0 && first.maxX == 2.5)
        #expect(last.maxX == size.width && last.width == 1 / scale)
        #expect(middle.minX == 150 && middle.width == 1 / scale)
        #expect(first.midY == middle.midY && first.midY > last.midY)
        #expect(first.maxY <= size.height && last.minY >= 0)
        #expect(first.height >= 1 / scale)
        #expect(layout.rect(for: RollNote(pitch: 60, start: 120, end: 121)) == nil)
    }
    let single = RollLayout(notes: [low], duration: 120, size: size, scale: 2)
    let bar = try #require(single.rect(for: low))
    #expect(abs(bar.midY - size.height / 2) < 2)
}

@Test func rollRapidScrubLimitsAudioRestartsAndCommitsRelease() {
    var scrub = RollScrub()
    let start = Date(timeIntervalSinceReferenceDate: 0)
    let previews = (0..<240).filter { index in
        scrub.preview(Double(index), at: start.addingTimeInterval(Double(index) / 240))
    }
    #expect(previews.first == 0)
    #expect(previews.count == 12)
    let commit = scrub.finish(239.5)
    #expect(commit)
    // A new click responds immediately, with no second seek on mouse-up.
    let click = scrub.preview(12, at: start.addingTimeInterval(1))
    #expect(click)
    let duplicate = scrub.finish(12)
    #expect(!duplicate)
}

@Test func rollRasterPreservesTopLeftCoordinatesAtRetinaScale() async throws {
    let notes = [RollNote(pitch: 108, start: 0, end: 1), RollNote(pitch: 21, start: 9, end: 10)]
    let raster = RollRaster(notes: notes, duration: 10, size: CGSize(width: 300, height: 84), scale: 2)
    let rendered = await raster.render()
    let image = try #require(rendered)
    #expect(image.width == 600 && image.height == 168)
    let data = try #require(image.dataProvider?.data)
    let bytes = try #require(CFDataGetBytePtr(data))
    func hasInk(x: Int, rows: Range<Int>) -> Bool {
        rows.contains { bytes[$0 * image.bytesPerRow + x * 4] > 0 }
    }
    #expect(hasInk(x: 20, rows: 0..<84))
    #expect(!hasInk(x: 20, rows: 84..<168))
    #expect(hasInk(x: 580, rows: 84..<168))
    #expect(!hasInk(x: 580, rows: 0..<84))
}
