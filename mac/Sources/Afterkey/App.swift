import AfterkeyKit
import AppKit
import SwiftUI

@main
@MainActor
final class App: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    static func main() {
        if CommandLine.arguments.dropFirst().first == "--smoke" {
            Task {
                do {
                    try await smoke(CommandLine.arguments)
                    exit(0)
                } catch {
                    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
                    exit(1)
                }
            }
            dispatchMain()
        }
        launch()
    }

    private static func launch() {
        let app = NSApplication.shared
        let store: URL
        do {
            store = try LibraryLocation.resolve(environment: ProcessInfo.processInfo.environment)
            // Validate ownership before touching any recovery markers.
            _ = try Runtime.current.open(store)
        } catch {
            let alert = NSAlert()
            alert.messageText = "Couldn’t verify the Afterkey library"
            alert.informativeText = error.localizedDescription
            app.activate()
            alert.runModal()
            return
        }
        let delegate = App(store: store)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    private(set) var status: StatusItem!

    private let preferences = PanelPreferences()
    let popover = NSPopover()
    private let store: URL

    init(store: URL) {
        self.store = store
        super.init()
    }

    private lazy var client = Client(store: store)
    private enum Lifecycle { case running, finishing, stopped }
    private var lifecycle = Lifecycle.running
    private lazy var audition = Audition(client: client)
    private lazy var queue = JobQueue(service: client, pending: Pending(store: store))
    private lazy var delivery = Delivery(client: client, exports: MIDIExport(store: store))

    func applicationDidFinishLaunching(_ notification: Notification) {
        status = StatusItem(onDrop: { [weak self] urls in
            guard let self else { return }
            queue.enqueue(urls)
        }, onClick: { [weak self] in self?.toggle() })
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(
            rootView: Panel(preferences: preferences, queue: queue, audition: audition, delivery: delivery,
                             choose: { [weak self] in self?.choose() },
                             diagnostics: { [weak self] in self?.diagnose() })
        )
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.popover.isShown,
                  event.window === self.popover.contentViewController?.view.window,
                  !(event.window?.firstResponder is NSTextView) else { return event }
            let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
            if event.keyCode == 53 && flags.isEmpty {
                if self.preferences.showingSettings { self.preferences.showingSettings = false }
                else { self.popover.performClose(nil) }
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers == "," {
                self.preferences.showingSettings = true
                return nil
            }
            if flags == .command, event.charactersIgnoringModifiers == "v" {
                if !event.isARepeat {
                    self.preferences.showingSettings = false
                    self.queue.paste(.general)
                }
                return nil
            }
            guard !self.preferences.showingSettings else { return event }
            guard !(event.window?.firstResponder is NSControl) || flags == .command else { return event }
            if self.audition.handle(event, flags: flags) { return nil }
            if flags.isEmpty, event.keyCode == 125 || event.keyCode == 126 {
                self.delivery.moveSelection(by: event.keyCode == 125 ? 1 : -1, in: self.queue.visibleRecents)
                let next = self.delivery.selected(in: self.queue.visibleRecents).flatMap(Take.init)
                if next != self.audition.take { self.audition.expand(next) }
                return nil
            }
            if flags == .command, let key = event.charactersIgnoringModifiers, key == "s" || key == "r",
               let row = self.delivery.selected(in: self.queue.visibleRecents) {
                if !event.isARepeat {
                    if key == "s" { self.delivery.save(row) } else { self.delivery.reveal(row) }
                }
                return nil
            }
            return event
        }
        delivery.dismiss = { [weak self] in self?.popover.performClose(nil) }
        queue.start()
        observeStatus()
    }

    private func diagnose() {
        popover.performClose(nil)
        Task {
            let alert = NSAlert()
            alert.messageText = "Afterkey diagnostics"
            do {
                try await client.verify()
                alert.informativeText = "Native library ready.\n" + Diagnostics.report(runtime: .current)
            } catch { alert.informativeText = error.localizedDescription }
            guard lifecycle == .running else { return }
            NSApp.activate()
            alert.runModal()
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if lifecycle == .stopped { return .terminateNow }
        guard lifecycle == .running else { return .terminateCancel }
        popover.performClose(nil)
        audition.hide()
        if queue.busy {
            let alert = NSAlert()
            alert.messageText = "Finish processing before quitting?"
            alert.informativeText = "Afterkey will quit after the queue finishes. New drops will be disabled. Click the menu bar icon to stop waiting."
            alert.addButton(withTitle: "Finish and Quit")
            alert.addButton(withTitle: "Cancel Quit").keyEquivalent = "\u{1b}"
            NSApp.activate()
            guard alert.runModal() == .alertFirstButtonReturn else { return .terminateCancel }
        }
        // Keep the main run loop available to the queue until the last poll.
        lifecycle = .finishing
        status.stopAcceptingDrops()
        Task {
            await queue.finish()
            lifecycle = .stopped
            sender.terminate(nil)
        }
        return .terminateCancel
    }

    private func observeStatus() {
        withObservationTracking {
            popover.appearance = preferences.mode.appearance
            let accent = preferences.accent
            status.setAccent(NSColor(name: nil) { appearance in
                accent.color(dark: appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
            })
            status.update(busy: queue.busy, completed: queue.unread)
        } onChange: { [weak self] in
            Task { @MainActor in self?.observeStatus() }
        }
    }

    private func toggle() {
        if lifecycle != .running {
            guard queue.finishing, queue.busy else { return }
            let alert = NSAlert()
            alert.messageText = "Stop waiting and quit?"
            alert.informativeText = "Submitted recordings can resume on launch. Drop any files still waiting for import again."
            alert.addButton(withTitle: "Keep Waiting")
            alert.addButton(withTitle: "Quit Now")
            NSApp.activate()
            if alert.runModal() == .alertSecondButtonReturn { queue.stopWaiting() }
            return
        }
        if popover.isShown {
            popover.performClose(nil)
            return
        }
        queue.opened()
        restoreAudition()
        popover.show(relativeTo: status.button.bounds, of: status.button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func restoreAudition() {
        if let take = audition.take {
            audition.expand(delivery.selected(in: queue.visibleRecents).flatMap(Take.init) == take ? take : nil)
        }
    }

    func popoverWillClose(_ notification: Notification) { audition.hide() }
    func applicationWillTerminate(_ notification: Notification) { audition.hide() }
    func applicationWillHide(_ notification: Notification) { audition.hide() }

    func applicationDidUnhide(_ notification: Notification) {
        if popover.isShown && audition.player == nil { restoreAudition() }
    }

    func popoverDidClose(_ notification: Notification) {
        preferences.showingSettings = false
        queue.closed()
    }

    private func choose() {
        popover.performClose(nil)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = true
        panel.prompt = "Import"
        NSApp.activate()
        panel.begin { [weak self] result in
            if NSApp.isActive { NSApp.deactivate() }
            guard result == .OK else { return }
            self?.queue.enqueue(panel.urls)
        }
    }
}
