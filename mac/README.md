# Afterkey for macOS

[Setup](../DEVELOPMENT.md#setup) · [Launch](Launch.md) · [Audition](Audition.md) · [Release runbook](Beta.md) · [Redistribution](Redistribution.md)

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

## Native queue and recovery

`Client` opens the native library and builds the ten Recent rows. Each row
prefers the newest result for the installed engine, falling back to an older
engine when necessary. Explicit selection pins a version for listening and
export. Refresh updates its playback availability without changing that pin.

`JobQueue` imports drops in order and observes each SDK submission as soon
as it starts. The SDK owns durable jobs, recovery and cancellation.
**Quit Now** detaches observers. Redrop anything still waiting for import.
A `partial` job leaves MIDI available. **Retry render** targets that exact
version, including historical versions.

Use `swift test --package-path mac --filter failedRenderExports` for a headless
repair check with a temporary library, one synthetic note and a missing
sample bank. It checks MIDI delivery, engine call counts and selection after
a newer version finishes. The full suite also needs local pasteboard access.
