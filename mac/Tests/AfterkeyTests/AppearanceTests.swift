import SwiftUI
import Testing
@testable import Afterkey

@MainActor @Test
func panelDefaultsAndSavedPreferences() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = PanelPreferences(defaults: defaults)
    #expect(settings.mode == .dark && settings.accent == .green)
    settings.showingSettings = true
    settings.mode = .light
    settings.accent = .violet
    let restored = PanelPreferences(defaults: defaults)
    #expect(restored.mode.appearance?.name == .aqua)
    #expect(restored.accent == .violet)
    #expect(!restored.showingSettings)
    restored.mode = .system
    #expect(PanelPreferences(defaults: defaults).mode.appearance == nil)
    defaults.set("unknown", forKey: "panelMode")
    #expect(PanelPreferences(defaults: defaults).mode.appearance?.name == .darkAqua)
}

@Test func swatchContrast() {
    for swatch in Accent.allCases {
        for dark in [false, true] {
            let color = swatch.color(dark: dark)
            func linear(_ channel: CGFloat) -> CGFloat {
                channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
            }
            let luminance = 0.2126 * linear(color.redComponent)
                + 0.7152 * linear(color.greenComponent) + 0.0722 * linear(color.blueComponent)
            let checkContrast = dark ? (luminance + 0.05) / 0.05 : 1.05 / (luminance + 0.05)
            #expect(checkContrast >= 4.5)
        }
    }
}

@MainActor @Test
func panelBackgroundStaysLegibleOverOppositeBackdrop() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let settings = PanelPreferences(defaults: defaults)
    settings.accent = .blue
    let store = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let client = Client(store: store, port: 18746)
    for mode in [PanelMode.light, .dark] {
        settings.mode = mode
        let panel = Panel(preferences: settings, queue: JobQueue(service: client),
                          audition: Audition(client: client),
                          delivery: Delivery(client: client, exports: MIDIExport(store: store)),
                          choose: {}, workbench: { _ in }, diagnostics: {})
        let view = NSHostingView(rootView: panel.background(mode == .light ? Color.black : .white))
        view.appearance = mode.appearance
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let sample = try #require(bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2))
        let rgb = try #require(sample.usingColorSpace(.sRGB))
        #expect(mode == .light ? rgb.brightnessComponent > 0.9 : rgb.brightnessComponent < 0.2)
    }
}

@MainActor @Test func upgradePreservesPreferencesWithoutOverwritingChanges() throws {
    let suite = UUID().uuidString, previous = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    let old = try #require(UserDefaults(suiteName: previous))
    defer {
        defaults.removePersistentDomain(forName: suite)
        old.removePersistentDomain(forName: previous)
    }
    old.set("Light", forKey: "panelMode")
    old.set("Blue", forKey: "panelAccent")
    defaults.set("Orange", forKey: "panelAccent")
    let settings = PanelPreferences(defaults: defaults, previous: old)
    #expect(settings.mode == .light && settings.accent == .orange)
    #expect(PanelPreferences(defaults: defaults).mode == .light)
}
