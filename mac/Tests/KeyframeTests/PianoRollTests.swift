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
