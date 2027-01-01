import SwiftUI

enum PanelMode: String, CaseIterable {
    case dark = "Dark", light = "Light", system = "System"

    var appearance: NSAppearance? {
        switch self {
        case .dark: NSAppearance(named: .darkAqua)
        case .light: NSAppearance(named: .aqua)
        case .system: nil
        }
    }
}

enum Accent: String, CaseIterable {
    static let defaultAccent: Accent = .blue
    case green = "Green", teal = "Teal", blue = "Blue", violet = "Violet",
         pink = "Pink", orange = "Orange"

    // Paired inks keep fine notes visible on both paper and charcoal.
    func color(dark: Bool) -> NSColor {
        let rgb: Int = switch self {
        case .green: dark ? 0x56DA91 : 0x087943
        case .teal: dark ? 0x53DAD2 : 0x007875
        case .blue: dark ? 0x70B6FF : 0x1463C6
        case .violet: dark ? 0xBE9BFF : 0x7441C6
        case .pink: dark ? 0xFF8DB2 : 0xBC2862
        case .orange: dark ? 0xFFAC61 : 0xA34B05
        }
        return NSColor(srgbRed: CGFloat(rgb >> 16) / 255, green: CGFloat(rgb >> 8 & 255) / 255,
                       blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}

@Observable @MainActor
final class PanelPreferences {
    private let defaults: UserDefaults
    var showingSettings = false
    var mode: PanelMode { didSet { defaults.set(mode.rawValue, forKey: "panelMode") } }
    var accent: Accent { didSet { defaults.set(accent.rawValue, forKey: "panelAccent") } }

    convenience init() {
        self.init(defaults: .standard, previous: UserDefaults(suiteName: "local.pianolab.Keyframe"))
    }

    init(defaults: UserDefaults, previous: UserDefaults? = nil) {
        self.defaults = defaults
        for key in ["panelMode", "panelAccent"] where defaults.string(forKey: key) == nil {
            if let value = previous?.string(forKey: key) { defaults.set(value, forKey: key) }
        }
        mode = PanelMode(rawValue: defaults.string(forKey: "panelMode") ?? "") ?? .dark
        accent = Accent(rawValue: defaults.string(forKey: "panelAccent") ?? "") ?? .defaultAccent
    }
}

struct PanelSettings: View {
    @Bindable var preferences: PanelPreferences
    var setup: () -> Void = {}
    @Environment(\.colorScheme) private var scheme

    // A fixed sample keeps the preview independent of the library and player.
    private static let sample = [60, 64, 67, 72, 67, 69, 65, 64, 62, 67, 71, 74, 72, 69, 67, 64]
        .enumerated().flatMap { index, pitch in
            let start = Double(index)
            var notes = [RollNote(pitch: pitch, start: start, end: start + 0.9)]
            if index.isMultiple(of: 4) {
                notes.append(RollNote(pitch: pitch - 12, start: start, end: start + 3.8))
            }
            return notes
        }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ZStack {
                Text("Settings").font(.title2.bold())
                HStack {
                    Button { preferences.showingSettings = false } label: {
                        Label("Back", systemImage: "chevron.left")
                    }.buttonStyle(.plain)
                    Spacer()
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Appearance").font(.headline)
                Picker("Appearance", selection: $preferences.mode) {
                    ForEach(PanelMode.allCases, id: \.self) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }.pickerStyle(.segmented).labelsHidden()
            }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Accent color").font(.headline)
                    Spacer()
                    Text(preferences.accent.rawValue).foregroundStyle(.secondary)
                }
                HStack(spacing: 0) {
                    ForEach(Accent.allCases, id: \.self) { choice in
                        let selected = preferences.accent == choice
                        Button { preferences.accent = choice } label: {
                            Circle().fill(Color(nsColor: choice.color(dark: scheme == .dark)))
                                .frame(width: 30, height: 30)
                                .overlay {
                                    if selected {
                                        Image(systemName: "checkmark").font(.headline.bold())
                                            .foregroundStyle(scheme == .dark ? Color.black : .white)
                                    }
                                }
                                .frame(maxWidth: .infinity, minHeight: 40)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(choice.rawValue)
                            .accessibilityLabel(choice.rawValue)
                            .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .padding(14)
            .background(.primary.opacity(0.055), in: .rect(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 12) {
                Text("Preview").font(.headline)
                GeometryReader { proxy in
                    NoteLayer(notes: Self.sample, duration: 16, size: proxy.size)
                        .clipShape(.rect(cornerRadius: 7))
                }.frame(height: 84)
                HStack {
                    Image(nsImage: StatusGlyph.frames(busy: false, reduceMotion: true)[0])
                        .overlay(alignment: .bottomTrailing) {
                            Circle().fill(Color.accentColor).frame(width: 5, height: 5)
                                .offset(x: -1, y: -1)
                        }
                    Text("Queue finished").font(.callout).foregroundStyle(.secondary)
                }
            }.accessibilityElement(children: .ignore)
                .accessibilityLabel("Piano roll and menu bar completion preview")
            Spacer()
            Divider()
            HStack {
                Spacer()
                if Distribution.packaged { Button("Kasper Setup…", action: setup) }
                Button("Restore Defaults") {
                    preferences.mode = .dark
                    preferences.accent = .defaultAccent
                }.disabled(preferences.mode == .dark && preferences.accent == .defaultAccent)
            }
        }.padding(18)
    }
}
