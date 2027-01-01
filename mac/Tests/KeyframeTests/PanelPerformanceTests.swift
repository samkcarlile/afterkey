import AVFoundation
import Darwin
import SwiftUI
import Testing
@testable import Keyframe

// Count SwiftUI updates observing the real playhead. This is a pacing proxy,
// not a count of frames presented by the compositor.
@MainActor private final class PanelUpdates {
    var times: [TimeInterval] = []
}

private struct ObservedPanel: View {
    let panel: Panel
    let updates: PanelUpdates

    var body: some View {
        panel.onChange(of: panel.audition.position) {
            updates.times.append(ProcessInfo.processInfo.systemUptime)
        }
    }
}

private struct CPUInterval {
    let start = ProcessInfo.processInfo.systemUptime
    let ticks = clock()

    func report(_ label: String) {
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        let cpu = Double(clock() - ticks) / Double(CLOCKS_PER_SEC)
        print("PERF panel", label, "wall s", elapsed, "CPU s", cpu, "% of one core", 100 * cpu / elapsed)
    }
}

// Run alone with the synthetic native store from mac/performance and its API.
@MainActor @Test(.enabled(if: ProcessInfo.processInfo.environment["KEYFRAME_PANEL_PERF"] != nil))
func livePanelPerformance() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["KEYFRAME_PANEL_PERF"])
    try #require(path.hasPrefix("/"))
    let store = URL(filePath: path)
    let client = Client(store: store, port: 28746)
    let queue = JobQueue(service: client)
    queue.opened()
    for _ in 0..<200 where queue.recents.isEmpty && queue.error == nil {
        try await Task.sleep(for: .milliseconds(25))
    }
    let row = try #require(queue.recents.first)
    let take = try #require(Take(row))
    try #require(take.duration >= 4)
    let delivery = Delivery(client: client, exports: MIDIExport(store: store))
    delivery.selection = row.id
    let audition = Audition(client: client, offline: true)
    let defaults = try #require(UserDefaults(suiteName: UUID().uuidString))
    let preferences = PanelPreferences(defaults: defaults)
    let panel = Panel(preferences: preferences, queue: queue, audition: audition, delivery: delivery,
                      choose: {}, workbench: { _ in }, diagnostics: {})
    let updates = PanelUpdates()
    _ = NSApplication.shared
    let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 368, height: 532),
                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    window.hidesOnDeactivate = false
    window.ignoresMouseEvents = true
    window.level = .floating
    window.appearance = preferences.mode.appearance
    window.contentView = NSHostingView(rootView: ObservedPanel(panel: panel, updates: updates))
    defer {
        audition.hide()
        queue.closed()
        window.close()
    }
    window.center()
    window.orderFrontRegardless()
    audition.expand(take)
    for _ in 0..<200 where audition.player == nil && audition.failure == nil {
        try await Task.sleep(for: .milliseconds(25))
    }
    let player = try #require(audition.player)
    try await Task.sleep(for: .seconds(1))
    try #require(window.isVisible)
    print("PERF panel rows", queue.recents.count, "unoccluded", window.occlusionState.contains(.visible))

    let idle = CPUInterval()
    try await Task.sleep(for: .seconds(3))
    idle.report("paused")
    #expect(audition.position == 0)

    updates.times.removeAll()
    let active = CPUInterval()
    audition.toggle()
    let start = ContinuousClock.now
    // Pace 44.1 kHz manual output in 20 ms blocks. No audio goes to a device.
    for i in 1...150 {
        try await Task.sleep(until: start + .milliseconds(i * 20), clock: .continuous)
        if i == 50 || i == 100 { audition.select(i == 50) }
        _ = try player.render(frames: 882)
    }
    active.report("playing")
    let times = updates.times
    try #require(times.count > 1)
    let gaps = zip(times, times.dropFirst()).map { ($1 - $0) * 1000 }.sorted()
    print("PERF panel updates", times.count, "position s", audition.position,
          "gap ms median/p95/max", gaps[gaps.count / 2], gaps[gaps.count * 95 / 100], gaps[gaps.count - 1])
    audition.pause()
    #expect(abs(audition.position - 3) < 0.001)
}
