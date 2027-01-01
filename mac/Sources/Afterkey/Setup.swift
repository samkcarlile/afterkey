import SwiftUI

@Observable @MainActor
final class ModelSetup {
    let size = Bundle.main.object(forInfoDictionaryKey: "ModelBytes") as? Int ?? 0
    var message = ""
    var received = 0
    var busy = false
    var done = false
    var repair = false
    private var cancelled = false
    private var process: Process?
    private var window: NSWindow?

    func installed() -> Bool {
        let check = Process()
        Distribution.configure(check, root: Bundle.main.resourceURL!, action: "setup", arguments: ["check"])
        do {
            try check.run()
            check.waitUntilExit()
            return check.terminationStatus == 0
        } catch { return false }
    }

    func show(preferences: PanelPreferences, repair: Bool, finish: @escaping () -> Void) {
        if let window {
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            return
        }
        self.repair = repair
        done = false
        message = ""
        let screen = SetupScreen(model: self, preferences: preferences) { [weak self] in
            self?.window?.close()
            self?.window = nil
            finish()
        }
        let panel = NSWindow(contentViewController: NSHostingController(rootView: screen))
        panel.styleMask = [.titled, .fullSizeContentView]
        panel.titlebarAppearsTransparent = true
        panel.titleVisibility = .hidden
        panel.title = "Afterkey"
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.appearance = preferences.mode.appearance
        panel.center()
        window = panel
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func cancel() {
        cancelled = true
        if process?.isRunning == true { process?.terminate() }
    }

    func run() async {
        guard !busy else { return }
        busy = true
        cancelled = false
        received = 0
        message = "Checking Kasper…"
        defer { busy = false; process = nil }
        let child = Process()
        process = child
        Distribution.configure(child, root: Bundle.main.resourceURL!, action: "setup")
        let pipe = Pipe()
        child.standardOutput = pipe
        child.standardError = pipe
        do {
            try child.run()
            for try await line in pipe.fileHandleForReading.bytes.lines {
                switch line {
                case "verify": message = "Verifying the download…"
                case "prepare": message = "Preparing Kasper with a short piano test…"
                case let line where line.hasPrefix("download "):
                    received = Int(line.dropFirst(9)) ?? 0
                    message = "Downloading · \(100 * received / size)%"
                default:
                    if line.count < 100 && line.hasSuffix("again.") { message = line }
                }
            }
            child.waitUntilExit()
            if cancelled { message = "Setup cancelled. Retry whenever you’re ready." }
            else if child.terminationStatus == 0 { done = true }
            else if !message.hasSuffix("again.") { message = "Setup stopped. Check your connection and try again." }
        } catch { message = "Couldn’t start setup. Reopen Afterkey and try again." }
    }
}

private struct SetupScreen: View {
    let model: ModelSetup
    let preferences: PanelPreferences
    let finish: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = Color(nsColor: preferences.accent.color(dark: scheme == .dark))
        VStack(spacing: 16) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 80, height: 80)
            Text(model.done ? "You’re ready to play" : "Set up Afterkey").font(.largeTitle.bold())
            if model.done {
                VStack(alignment: .leading, spacing: 16) {
                    Label("Drop a recording onto the menu bar icon", systemImage: "menubar.arrow.up.rectangle")
                    Label("Listen back", systemImage: "headphones")
                    Label("Drag the MIDI into your DAW", systemImage: "pianokeys")
                }.font(.body.weight(.medium)).padding()
                Button("Get Started", action: finish).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            } else {
                Text("Kasper ensemble  ·  \(model.size / 1_048_576) MiB").font(.headline).foregroundStyle(accent)
                Text("Your recordings stay on this Mac. Once set up, you can transcribe and export MIDI offline.\nThe first piano test can take a little longer.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary).lineSpacing(3)
                if model.busy {
                    if model.received > 0 && model.received < model.size {
                        ProgressView(value: Double(model.received), total: Double(model.size))
                    } else { ProgressView().controlSize(.small) }
                }
                Text(model.message).multilineTextAlignment(.center).font(.callout)
                HStack {
                    if model.busy {
                        if model.received < model.size && !model.message.hasPrefix("Preparing") {
                            Button("Cancel") { model.cancel() }
                        }
                    } else {
                        Button(model.repair ? "Back" : "Quit") {
                            if model.repair { finish() } else { NSApp.terminate(nil) }
                        }
                        Button(model.message.isEmpty ? (model.repair ? "Check & Repair" : "Download & Set Up") : "Retry") {
                            Task { await model.run() }
                        }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .controlSize(.large).tint(accent)
        .padding(32).frame(width: 444, height: 440)
        .background(scheme == .dark ? Color(red: 0.09, green: 0.095, blue: 0.105) : Color(white: 0.97))
    }
}
