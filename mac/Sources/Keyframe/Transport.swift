import SwiftUI

struct Transport: View {
    let audition: Audition
    let take: Take
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let error = audition.failure {
            HStack {
                Text(error).font(.callout).lineLimit(3).help(error)
                Spacer()
                Button("Retry") { audition.expand(take) }
            }
        } else if audition.player != nil {
            VStack(spacing: 8) {
                PianoRoll(notes: audition.notes, duration: take.duration,
                          position: audition.position, seek: { audition.seek($0) })
                    .frame(height: 84)
                HStack(spacing: 6) {
                    Button(action: audition.toggle) {
                        Image(systemName: audition.playing ? "pause.fill" : "play.fill")
                            .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: audition.playing)
                            .frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(audition.playing ? "Pause" : "Play")
                    .help("Play or pause (Space)")
                    Text("\(time(audition.position)) / \(time(take.duration))")
                        .monospacedDigit().font(.callout).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Picker("Listen to", selection: Binding(get: { audition.midi }, set: { audition.select($0) })) {
                        Text("Original").tag(false)
                        Text("MIDI").tag(true)
                    }
                    .labelsHidden().pickerStyle(.segmented).frame(width: 148)
                    .help("Original (1), MIDI (2), switch (X)")
                }
            }
        } else {
            ProgressView("Loading audio…").controlSize(.small).frame(maxWidth: .infinity)
        }
    }

    private func time(_ seconds: Double) -> String {
        String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}
