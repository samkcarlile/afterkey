import AppKit
import AVFoundation
import Testing
@testable import Afterkey

@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["AFTERKEY_DELIVERY_FIXTURE"] != nil))
func syntheticAuditionLifecycle() async throws {
    let root = try #require(ProcessInfo.processInfo.environment["AFTERKEY_DELIVERY_FIXTURE"])
    let client = Client(store: URL(filePath: root).appending(path: "store"), port: 18746)
    let rows = try await client.recents()
    try #require(rows.count == 2 && rows.allSatisfy { $0.name == "Study.m4a" })
    let first = try #require(Take(rows[0]))
    let second = try #require(Take(rows[1]))
    let audition = Audition(client: client, offline: true)
    defer { audition.hide() }

    func loaded() async throws -> Playback {
        for _ in 0..<200 where audition.player == nil && audition.failure == nil {
            try await Task.sleep(for: .milliseconds(25))
        }
        try #require(audition.failure == nil)
        return try #require(audition.player)
    }
    func press(_ key: String, code: UInt16 = 0, shift: Bool = false) throws {
        let flags: NSEvent.ModifierFlags = shift ? .shift : []
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags,
            timestamp: 0, windowNumber: 0, context: nil, characters: key, charactersIgnoringModifiers: key,
            isARepeat: false, keyCode: code))
        #expect(audition.handle(event, flags: flags))
    }

    audition.expand(second)
    audition.expand(first)
    let old = try await loaded()
    #expect(audition.notes.count == rows[0].kasper?.noteCount)
    #expect(!audition.midi && !old.isPlaying)
    try press(" ", code: 49)
    try press("", code: 124, shift: true)
    try press("", code: 123)
    #expect(audition.position == 4)
    try press("2")
    #expect(audition.midi)
    try press("1")
    try press("x")
    #expect(audition.midi && old.isPlaying)
    _ = try old.render(frames: 4096)
    try await Task.sleep(for: .milliseconds(100))
    #expect(abs(audition.position - (4 + 4096 / 44100.0)) < 0.0001)
    audition.pause() // drag
    let silence = try old.render(frames: 512)
    let samples = try #require(silence.floatChannelData?[0])
    #expect(UnsafeBufferPointer(start: samples, count: 512).allSatisfy { $0 == 0 })
    audition.toggle()
    audition.expand(second)
    #expect(!old.isPlaying)
    #expect(throws: (any Error).self) { try old.play() }
    let current = try await loaded()
    #expect(audition.notes.count == rows[1].kasper?.noteCount)
    #expect(!audition.midi && !current.isPlaying && audition.position == 0)
    audition.seek(2)
    audition.toggle()
    audition.hide()
    #expect(!current.isPlaying && audition.notes.isEmpty && audition.player == nil)
    #expect(throws: (any Error).self) { try current.render(frames: 256) }
    audition.expand(second)
    let reopened = try await loaded()
    #expect(!reopened.isPlaying && audition.position == 2)
    audition.toggle()
    audition.expand(nil)
    #expect(!reopened.isPlaying && audition.take == nil)
}
