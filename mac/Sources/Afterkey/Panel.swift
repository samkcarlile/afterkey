import SwiftUI

struct Panel: View {
    private static let appIcon = Bundle.main.url(forResource: "Afterkey", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) }

    let preferences: PanelPreferences
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hasMoreBelow = false
    let queue: JobQueue
    let audition: Audition
    let delivery: Delivery
    let choose: () -> Void
    let workbench: (Recent?) -> Void
    let diagnostics: () -> Void

    // The popover material can stay dark when Light overrides the system.
    private var surface: Color {
        scheme == .dark ? Color(red: 0.09, green: 0.095, blue: 0.105) : Color(white: 0.97)
    }

    var body: some View {
        let accent = Color(nsColor: preferences.accent.color(dark: scheme == .dark))
        ZStack {
            library
                .opacity(preferences.showingSettings ? 0 : 1)
                .disabled(preferences.showingSettings)
                .allowsHitTesting(!preferences.showingSettings)
                .accessibilityHidden(preferences.showingSettings)
            if preferences.showingSettings {
                PanelSettings(preferences: preferences)
                    .transition(.opacity)
            }
        }
        .frame(width: 368, height: 532)
        .background(surface)
        .accentColor(accent)
        .tint(accent)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: preferences.showingSettings)
        .onChange(of: preferences.showingSettings) {
            if preferences.showingSettings { audition.pause() }
        }
    }

    @ViewBuilder private var library: some View {
        let pending = queue.items.filter { $0.failure == nil }
        let failed = queue.items.filter { $0.failure != nil }
        let recent = queue.visibleRecents
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HStack(spacing: 4) {
                    if let icon = Self.appIcon {
                        Image(nsImage: icon)
                            .renderingMode(.original)
                            .resizable()
                            .frame(width: 26, height: 26)
                            .accessibilityHidden(true)
                    }
                    Text("Afterkey").font(.title2.bold())
                }
                Spacer()
                Menu {
                    Button("Import…", action: choose)
                    Button("Paste Audio") { queue.paste(.general) }.keyboardShortcut("v")
                    Button("Refresh", action: queue.refresh)
                    Divider()
                    Button("Settings…") { preferences.showingSettings = true }.keyboardShortcut(",")
                    Button("Open Workbench") { workbench(nil) }
                    Button("Diagnostics…", action: diagnostics)
                    Divider()
                    Button("Quit Afterkey") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().accessibilityLabel("Afterkey menu")
            }
            Button(action: choose) {
                Label("Drop audio, paste (⌘V) or choose files", systemImage: "waveform.badge.plus")
                    .font(.headline).frame(maxWidth: .infinity)
                    .frame(height: recent.isEmpty && pending.isEmpty ? 86 : 50)
                    .background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 10))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(Color.accentColor, style: StrokeStyle(dash: [5, 4]))
                    }
            }
            .buttonStyle(.plain)
            .overlay {
                FileDropTarget(onDrop: queue.enqueue, onClick: choose).accessibilityHidden(true)
            }
            Text("For Voice Memos, drag to Finder first.").font(.caption).foregroundStyle(.secondary)
            if let message = queue.pasteError {
                HStack {
                    Text(message).font(.callout)
                    Spacer()
                    Button { queue.pasteError = nil } label: { Image(systemName: "xmark") }
                        .buttonStyle(.plain).accessibilityLabel("Dismiss paste error")
                }
            }
            if let error = queue.error {
                HStack {
                    Text(error).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button("Retry", action: queue.refresh)
                }
            }
            if let first = pending.first {
                heading("Queue", pending.count)
                queued(first, active: true)
            }
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(pending.dropFirst()) { queued($0) }
                        ForEach(failed) { item in
                            VStack(alignment: .leading) {
                                HStack {
                                    Image(systemName: "exclamationmark.triangle")
                                    name(item.name)
                                    Spacer()
                                    Button("Retry") { queue.retry(item) }
                                    Button { queue.dismiss(item) } label: {
                                        Image(systemName: "xmark")
                                    }.buttonStyle(.plain).accessibilityLabel("Dismiss failure")
                                }
                                Text(item.failure ?? "").font(.caption).lineLimit(3).help(item.failure ?? "")
                            }
                        }
                        heading("Recent", recent.count, refreshing: queue.refreshing)
                        if queue.refreshing && recent.isEmpty {
                            ProgressView("Loading recordings…").controlSize(.small)
                        } else if recent.isEmpty {
                            Text("No other recordings").foregroundStyle(.secondary)
                        }
                        ForEach(recent) { row in
                            RecordingRow(row: row, queue: queue, audition: audition, delivery: delivery,
                                         selected: delivery.selected(in: recent)?.id == row.id,
                                         workbench: { workbench(row) })
                                .id(row.kasper?.id)
                                .id(row.id)
                            Divider()
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    // Ignore the trailing spacing and divider once the last row is visible.
                    geometry.contentSize.height > geometry.visibleRect.maxY + 13
                } action: { _, more in
                    hasMoreBelow = more
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [surface.opacity(0), surface.opacity(0.9)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: 22)
                        .opacity(hasMoreBelow ? 1 : 0)
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hasMoreBelow)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .onChange(of: delivery.selection) {
                    if let id = delivery.selection { reader.scrollTo(id) }
                }
            }
            HStack {
                Text("Kasper Ensemble").fontWeight(.medium)
                Spacer()
                Button { workbench(delivery.selected(in: recent)) } label: {
                    Label("Open Workbench", systemImage: "arrow.up.right")
                }.buttonStyle(.link)
            }.font(.caption).foregroundStyle(.secondary)
                .padding(.top, -6)
        }
        .padding([.horizontal, .top], 18)
        .padding(.bottom, 9)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: pending.map(\.id))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: recent.map(\.id))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.17), value: audition.take)
        .onChange(of: delivery.selected(in: recent).flatMap(Take.init)) { _, selected in
            if audition.take != selected { audition.expand(nil) }
        }
    }

    private func heading(_ title: String, _ count: Int, refreshing: Bool = false) -> some View {
        HStack {
            Text(title).font(.headline)
            if refreshing && count > 0 {
                ProgressView().controlSize(.mini).accessibilityLabel("Refreshing recordings")
            }
            Spacer()
            Text("\(count)").foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private func name(_ value: String) -> some View {
        Text(value).lineLimit(1).truncationMode(.middle).help(value).accessibilityLabel(value)
    }

    private func queued(_ item: QueueItem, active: Bool = false) -> some View {
        HStack {
            if active { ProgressView().controlSize(.small).accessibilityLabel("Processing") }
            name(item.name)
            Spacer()
            Text(item.stage)
                .contentTransition(.opacity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: item.stage)
                .font(.callout.weight(.medium)).fixedSize()
        }
    }
}

private struct RecordingRow: View {
    let row: Recent
    let queue: JobQueue
    let audition: Audition
    let delivery: Delivery
    let selected: Bool
    let workbench: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var file: PreparedMIDI?
    @State private var failure: String?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 8) {
            header
            if expanded, let take = Take(row) {
                Transport(audition: audition, take: take)
                    .transition(.opacity)
            }
        }
    }

    private var header: some View {
        HStack {
            if row.kasper != nil {
                Button {
                    delivery.selection = row.id
                    audition.expand(expanded ? nil : Take(row))
                } label: {
                    HStack(spacing: 5) {
                        if Take(row) != nil {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                .font(.caption.bold()).frame(width: 12).accessibilityHidden(true)
                        }
                        details
                    }
                }
                    .buttonStyle(.plain)
                    .focused($focused)
                    .onChange(of: focused) { if focused { delivery.selection = row.id } }
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityHint(Take(row) == nil ? "Select recording" :
                        (expanded ? "Collapse playback" : "Expand playback"))
                if let file, file.resultID == row.kasper?.id {
                    MIDIDrag(file: file, beforeDrag: audition.pause) {
                        self.file = nil
                        failure = "Copy missing. Refresh to restore."
                    }.frame(width: 74, height: 28)
                } else if failure != nil {
                    Button("Refresh", action: queue.refresh)
                } else {
                    ProgressView().controlSize(.small).accessibilityLabel("Preparing MIDI")
                }
                Menu {
                    Button("Save As…") { delivery.save(row) }
                    Button("Reveal MIDI in Finder") { delivery.reveal(row) }
                    Button("Open in Workbench", action: workbench)
                    if row.kasper?.isHistorical == true {
                        Divider()
                        Button("Transcribe with current defaults") { queue.run(row) }
                    } else if row.kasper?.audioAvailable == false {
                        Divider()
                        Button("Retry render") { queue.run(row) }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle").font(.title3)
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden)
                .fixedSize().accessibilityLabel("MIDI options for \(row.name)")
            } else {
                details
                Button("Transcribe") { queue.run(row) }
                Button(action: workbench) { Image(systemName: "arrow.up.right") }
                    .accessibilityLabel("Open in Workbench")
            }
        }
        .padding(4)
        .background(selected ? Color.accentColor.opacity(0.12) : .clear, in: .rect(cornerRadius: 6))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: selected)
        .task(id: queue.recentRevision) {
            guard row.kasper != nil else { return }
            file = nil
            failure = nil
            do {
                let url = try await delivery.prepare(row)
                if !Task.isCancelled { file = url }
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    private var expanded: Bool {
        selected && audition.take?.clip == row.id && audition.take?.result == row.kasper?.id
    }

    private var details: some View {
        let seconds = Int(row.duration)
        return VStack(alignment: .leading, spacing: 3) {
            Text(row.name).fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(row.name)
            HStack {
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60)).monospacedDigit()
                if let result = row.kasper {
                    Text(result.noteCount == 0 ? "No notes detected" : "· \(result.noteCount) notes")
                    if !result.audioAvailable { Text("MIDI only") }
                }
            }.font(.caption).foregroundStyle(.secondary)
            if row.kasper?.isHistorical == true {
                Text("Saved version · Defaults differ").font(.caption)
            } else if row.id == queue.reusedID { Text("Already transcribed").font(.caption) }
            if let failure { Text(failure).font(.caption).lineLimit(2).help(failure) }
        }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
    }
}
