# Mac App Backlog

## Features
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
- [ ] Update bundled FFmpeg from 7.1.1 to the latest 7.1 maintenance release (7.1.6 as of January 2027) before distribution. Review applicable [security fixes](https://ffmpeg.org/security.html), refresh verified source pins, checksums, build inputs and corresponding-source/license artifacts. Verify WAV/AAC/MP3 imports, exact MIDI regression parity (review any audio differences), and rerun the isolated local DMG build and offline acceptance checks. See [FFmpeg packaging](../mac/ffmpeg.md) and [release runbook](../mac/Beta.md).

## Maintenance
- [ ] Audit the 5.5 GB local checkout and reclaim space where practical. Check for shared files before estimating savings from Python caches and Swift build artifacts. Preserve recordings, annotations, experiment results, model weights and the separate Python environments. Document safe cleanup steps, measure actual space recovered and verify the Mac build and both models afterward.
