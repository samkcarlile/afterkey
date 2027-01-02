# Mac App Backlog

## Features
- [ ] Show third-party credits and licenses on an **About** page or at the bottom of Settings. Make the [bundled notices](../mac/Notices.md) readable offline and link to the corresponding source for the bundled FFmpeg version.
- [ ] Copy MIDI with ⌘C on the selected transcript or choose **Copy MIDI** from a transcript’s ⋯ menu. Copy the same MIDI as dragging that item. Verify that ⌘V pastes it into Logic Pro and Bitwig Studio.
- [x] Clipboard import — paste copied audio into the open menu bar panel to start transcription.
- [x] Settings page — accessible via the top-right ⋯ menu.
  - [x] Customizable app accent color (default blue).
  - [x] Light/dark mode — treat the current appearance as light mode and design a genuinely dark theme.

## UI Polish
- [ ] Match the Sound app icon and popover title icon to the selected accent color. Keep the menu bar symbol and its activity states unchanged.
- [x] Add subtle animations, transitions, and loading/progress indicators throughout.
- [x] Refine menu bar icon states while preserving the existing design.
  - [x] Subtle motion to indicate transcription progress.
  - [x] Use the app accent color for the completion dot.

## Performance
- [x] Improve piano roll scrolling performance, particularly during rapid scrolling.
- [x] Complete the [P0–P5 performance plan](performance-plan.md) and [record release measurements](../EXPERIMENTS.md#p5--final-release-comparison).
- [ ] Investigate jitter when scrolling Recent on a 120 Hz display. Use Instruments to measure frame presentation in the live popover with synthetic recordings. Compare steady trackpad scrolling and momentum with and without a list refresh. See the [scrolling benchmark](../EXPERIMENTS.md#2027-01-01--recent-list-scrolling).
- [ ] Publish each Kasper result as soon as it is ready. Compare first MIDI and total batch time against P5, including mixed hits, failure recovery and exact MIDI bytes.
- [ ] Profile device playback latency, SwiftUI frame pacing and energy use with Instruments on synthetic recordings. Separate idle, paused, playing and scrubbing costs.
- [ ] Benchmark cold and warm Recent refreshes above 4,096 recordings before considering a persistent index. Verify freshness after CLI and workbench writes.
- [ ] If clean-launch verification fails again, capture startup timing and service readiness without logging recording names, paths or predictions.

## Release blockers
- [x] Upgrade bundled FFmpeg from 7.1.1 to 7.1.6. Verified upstream signature, notices, [musical parity and offline release rehearsal](../EXPERIMENTS.md#ffmpeg-716-maintenance), including a rebuild from the [corresponding source](../mac/ffmpeg.md). Recheck upstream before public distribution.

## Maintenance
- [ ] Audit the 5.5 GB local checkout and reclaim space where practical. Check for shared files before estimating savings from Python caches and Swift build artifacts. Preserve recordings, annotations, experiment results, model weights and the separate Python environments. Document safe cleanup steps, measure actual space recovered and verify the Mac build and both models afterward.
