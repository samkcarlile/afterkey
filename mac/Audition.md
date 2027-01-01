# Keyframe audition

Click a recording with a chevron to expand or collapse it. ↑ and ↓ move between ready rows. Each new take starts paused on Original. Missing renders and empty results keep their MIDI delivery controls.

Click or scrub the whole roll to seek. Its VoiceOver adjustable action moves by one second. Space plays or pauses. Use 1 for Original, 2 for MIDI, X to switch, and ← or → to seek one second (five with Shift). Dragging MIDI pauses playback. Escape dismisses and retains the position for reopening. Closing the row clears it.

## Silent verification

Run from the checkout root with access to macOS audio units.

```sh
./mac/build
codesign --verify mac/.build/Keyframe.app
swift test --package-path mac
PIANO_LAB_DATA="$(mktemp -d)" ./smoke
```

For the full suite, follow [the two-recording setup](README.md#reproduce-with-two-same-name-recordings) through the fixture test. With the verified scratch API still running, repeat as needed.

```sh
KEYFRAME_DELIVERY_FIXTURE="$D" swift test --package-path mac
kill "$api_pid"
```

The fixture and timing tests use offline rendering. For interactive checks use silent scratch WAVs of matching length, inspect both appearances, switch while playing, change rows and reopen after Escape. Check the paused cursor before resuming. Quit during playback with an idle queue. See [measurements and limitations](../EXPERIMENTS.md#2027-01-01--keyframe-phase-4).

## Checkout state

Phases 1–3 were uncommitted when Phase 4 was added. The four earlier Swift files already have the integration edits in this checkout. The [integration patch](../docs/keyframe-phase4.patch) records only those edits for Git. Do not apply it twice. To reconstruct on a separate copy with the original Phase 3 files present, use `git apply --check docs/keyframe-phase4.patch` then `git apply docs/keyframe-phase4.patch`. The Phase 4 commit alone lacks the earlier app and server.
