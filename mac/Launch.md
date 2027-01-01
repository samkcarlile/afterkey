# Afterkey on this Mac

For the standalone download, see the [private beta guide](Beta.md).

## Install or update from a checkout

Quit Afterkey from the menu bar first. From the configured checkout run

```sh
./mac/doctor
./mac/install
open "$HOME/Applications/Afterkey.app"
```

For later launches, press ⇧⌘G in Finder, enter `~/Applications` and
double-click Afterkey. Look for a waveform that flows into three horizontal notes in the menu bar.
You can also drag the installed app to the Dock for quick access.

The installer builds a release bundle, verifies the staged copy’s ad hoc
signature and replaces the installed Afterkey in one step. It never moves recordings.
An update from another checkout requires a verified active library.
Keep the configured checkout and installed dependencies in place. Rerun
`./mac/install` after moving the checkout or changing FFmpeg or Node.

For a build without installation, use `./mac/build release` or `./mac/build`
for debug. Both write to the same hidden `mac/.build/Afterkey.app`. Use
`open -R mac/.build/Afterkey.app` to reveal that build in Finder.

### Upgrading from Keyframe

Quit Keyframe and stop any old `./dev` process before installing. The new
bundle installs alongside the old one. Open Afterkey and replace any Dock
or login item shortcuts. The old bundle expects the previous API identity.
Use only Afterkey with this checkout.

Afterkey reads existing appearance preferences and unfinished imports.
An activated library stays in its [original folder](../docs/library.md).
No file move or reimport is required.

## Use Afterkey

Drop local audio on the icon or click to import. For Voice Memos, drag to
Finder first. A promised file alone won’t work. Leave temporary files in
place until imported. Each row offers a MIDI grip, Save As and Reveal
for completed results. See [audition controls](Audition.md). Use **Open in
Workbench** on a row to compare that exact recording with Transkun. The
footer opens the selected take and the top menu opens the workbench home.

With the panel open, press **⌘V** or choose **⋯ → Paste Audio** to start
transcription. You can copy one or more audio files from Finder or paste
embedded audio from an app that supplies a standard audio type. Plain text
paths and project-specific clipboard formats are unsupported. Afterkey
reads the clipboard only on paste. If importing embedded audio fails,
Retry uses the original snapshot even if you have since copied something else.

Open **⋯ → Settings** or press **⌘,**. Choose Dark (default), Light or
System and one of six accent colors. Changes save immediately. The preview
uses sample notes. Back or Escape returns to the recordings. Opening
Settings pauses playback while transcription continues.

The bottom note turns into three pulsing dots while processing. Reduce Motion keeps
the dots still. A dot in your accent color means the queue finished while
the panel was closed. Open the panel to clear it and check for any failures.

## If something goes wrong

- **Diagnostics…** checks the API connection, checkout, tools, samples
  and worker prerequisites. The read-only command `./mac/doctor` checks
  local prerequisites without starting the app. Follow [setup](../README.md)
  for missing tools. Static checks cannot guarantee an inference will succeed.
- Afterkey checks service name, major, readiness and the local collection
  marker on 127.0.0.1 port 18746. It starts the checkout API if needed.
  Port 5173 is used only on demand. The workbench must serve its expected
  title and proxy health for the same store. A conflict leaves the listener
  alone. Check the other instance and its PIANO_LAB_DATA, then retry.
  These checks distinguish installations and do not authenticate local processes.
- An explicit `PIANO_LAB_DATA` takes precedence. Otherwise the app uses
  `~/Library/Application Support/Afterkey/Library` (or the existing
  Keyframe library on upgrade) when its collection ID
  matches the sibling `active` marker. A broken marker stops launch. Only
  an absent marker selects the legacy checkout’s ignored `.lab`. See
  [library migration](../docs/library.md) before switching checkouts.
- No browser, Vite or
  internet connection is required for conversion once set up. If web tools
  are missing, keep using MIDI export. Owned service output is discarded.
  The lab’s normal worker logs stay in the private store.
- Dismissal stops audition and leaves the queue running. **Cancel Quit**
  keeps the app open. **Finish and Quit** stops accepting drops and waits
  through queued work. If a worker stalls, click the status item and choose
  **Quit Now**. Submitted jobs retain recovery markers. Drop any files still
  waiting for import again on launch. Attached services remain running. Owned Vite stops
  on quit. The owned API can outlive the app until outstanding jobs finish.
- On relaunch Afterkey checks private clip ID markers in
  `afterkey-pending/` inside the store against published recents. Older
  or incomplete jobs use the API’s existing cache and job coordination.
  Drop files again if the import never reached a marker. Explicit worker
  errors offer Retry. A lost server during polling can require Retry too.
  Retry resumes polling the submitted job. If the service has restarted,
  the queue submits the imported clip again without re-uploading it.
  “Already transcribed” requires explicit confirmation of Kasper reuse
  from the API.

## Isolated release checks

Start with Afterkey closed, ports 18746 and 5173 free and no other Vite
instance for this checkout. Run from the root with a fresh scratch store.
To check the installed copy instead of the build output, use
`swift mac/clean-launch.swift --installed`.
The clean launch uses LaunchServices, a minimal PATH and a silent AAC.
The conversion test uses two synthetic six-second AACs, the native
pasteboard reader, queue and service controller, with no device playback.

```sh
set -e
./mac/build release
codesign --verify --strict mac/.build/Afterkey.app
swift mac/clean-launch.swift
swift test --package-path mac
PIANO_LAB_DATA="$(mktemp -d)" ./smoke

D=$(mktemp -d)
export PIANO_LAB_DATA="$D/store"
mkdir "$D/store" "$D/A" "$D/B" "$D/Copy"
./piano fixtures
ffmpeg -loglevel error -ss 49 -t 6 -i "$D/store/suite/fluid-room.m4a" "$D/A/Study.m4a"
ffmpeg -loglevel error -ss 24 -t 6 -i "$D/store/suite/fluid-room.m4a" "$D/B/Study.m4a"
cp "$D/A/Study.m4a" "$D/Copy/Renamed.m4a"
echo broken > "$D/Bad.m4a"
AFTERKEY_RELEASE_FIXTURE="$D" swift test --package-path mac --filter releaseConversion

.venv/bin/python -m uvicorn lab.api:app --host 127.0.0.1 --port 18746 > "$D/api.log" 2>&1 &
api_pid=$!
trap 'kill "$api_pid" || true' EXIT
curl --retry 6 --retry-connrefused -fsS http://127.0.0.1:18746/api/health > "$D/health.json"
kill -0 "$api_pid"
AFTERKEY_DELIVERY_FIXTURE="$D" AFTERKEY_SERVICE_FIXTURE=1 swift test --package-path mac
kill "$api_pid"
trap - EXIT
```

To inspect the link during releaseConversion, create `$D/inspect` before
that test. Open the URL written to `$D/link` in a named test session within
150 seconds. Look for the 41-note result. Rename inspect to inspected to
end the wait. Close only the test session.

For a physical check launch with
`open -n --env PIANO_LAB_DATA="$D/store" mac/.build/Afterkey.app` after
the test API exits. Use disposable arrangements and no playback. Drag the
41-note grip separately into Logic and Bitwig and verify the imported
region. Check direct Voice Memos only with a known synthetic memo. See
[physical results](../EXPERIMENTS.md#phase-5-physical-recheck).

## Performance checks

Run `./mac/performance` from the root with loopback port 28746 free. It
prints a fresh temporary directory containing synthetic data and logs.
Run `./mac/performance --panel` to include a brief visible, click-through
panel with offline playback. Run each on its own, without other workers.
See [the measurements](../EXPERIMENTS.md#p5--final-release-comparison)
for timing boundaries and caveats.

A single drop starts immediately. Up to three short recordings already
waiting can share a Kasper worker. The first MIDI in a batch may take
longer while the group finishes. Large uploads and submitted retries
are handled individually. Each imported recording has its own recovery
marker. The native player opens validated local WAVs directly when the
service supports it. Restart an older service to enable these changes.
