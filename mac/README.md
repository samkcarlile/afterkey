# Afterkey for macOS

[Setup](../README.md#setup) · [Launch](Launch.md) · [Audition](Audition.md) · [Local DMG](Beta.md)

The app uses [AfterkeyKit](../kit/README.md) directly. It has no port,
worker service or setup download. Use the checkout root on macOS 15 or
later with Swift 6. Keep personal recordings out of test libraries.

```sh
./afterkey test
./mac/build
swift test --package-path mac
```

## Reproduce with two same-name recordings

Use a fresh temporary folder. The first test generates two MIDI files
named by recording ID and verifies reuse after reopening. The second
checks delivery through an isolated pasteboard and offline audio playback.

```sh
D=$(mktemp -d)
mkdir "$D/fixtures" "$D/A" "$D/B" "$D/Copy"
PIANO_LAB_DATA="$D/fixtures" ./piano fixtures
ffmpeg -loglevel error -ss 49 -t 6 -i "$D/fixtures/suite/fluid-room.m4a" "$D/A/Study.m4a"
ffmpeg -loglevel error -ss 24 -t 6 -i "$D/fixtures/suite/fluid-room.m4a" "$D/B/Study.m4a"
cp "$D/A/Study.m4a" "$D/Copy/Renamed.m4a"
echo broken > "$D/Bad.m4a"
AFTERKEY_RELEASE_FIXTURE="$D" swift test --package-path mac --filter releaseConversion
AFTERKEY_DELIVERY_FIXTURE="$D" swift test --package-path mac
```

To check actual panel focus and dragging, quit other Afterkey instances,
then launch the isolated copy in the same shell.

```sh
open -n --env AFTERKEY_LIBRARY="$D/store" mac/.build/Afterkey.app
```

Expand the 41-note row, play, switch 1 → 2 → X, close with Escape and
reopen. Verify focus and paused position. Drag its grip into an empty
disposable DAW arrangement and check the imported region. Quit the test app.
Use `./mac/performance` for timing or `./mac/performance --panel` to include
a brief visible click-through panel with offline playback.
