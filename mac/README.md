# Keyframe for macOS

[Install and troubleshoot](Launch.md) · [Audition controls](Audition.md) · [Project setup](../README.md#setup)

The menu bar app imports recordings, queues Kasper transcriptions and
exports MIDI. It starts or attaches to a verified local API. The integration
checks below start a separate test API. Run them from the checkout root on
macOS 15 or later with Swift 6.

## Reproduce the Phase 2 check

Start with port 18746 free and no previous Keyframe instance. Use one shell
so the API and app point at the same temporary directory.

```bash
set -e
./mac/build
codesign --verify mac/.build/Keyframe.app
swift test --package-path mac
PIANO_LAB_DATA="$(mktemp -d)" ./smoke

export PIANO_LAB_DATA="$(mktemp -d)"
D="$PIANO_LAB_DATA"
./piano fixtures
mkdir "$D/Drop" "$D/Batch"
for spec in 'Drop/Attack:49' 'Batch/01:24' 'Batch/03:40' 'Existing:5'; do
  ffmpeg -loglevel error -ss "${spec#*:}" -t 6 -i "$D/suite/fluid-room.m4a" "$D/${spec%:*}.m4a"
done
echo broken > "$D/Batch/02.m4a"
.venv/bin/python -m uvicorn lab.api:app --host 127.0.0.1 --port 18746 > "$D/api.log" 2>&1 &
api_pid=$!
api=http://127.0.0.1:18746/api
curl --retry 6 --retry-connrefused -fsS "$api/health" > "$D/health.json"
.venv/bin/python -c 'import json,sys; assert json.load(open(sys.argv[1])) == dict(service="keyframe",ready=True,api_major=1,collection_id=open(sys.argv[2]).read().strip())' "$D/health.json" "$D/collection_id"
curl -fsS -F file=@"$D/Existing.m4a" "$api/clips" > "$D/existing.json"
open -n --env PIANO_LAB_DATA="$D" mac/.build/Keyframe.app
open "$D/Drop"
echo "$D/Batch"
```

1. Drag Attack.m4a from Finder onto the closed staggered bars. Check focus,
   activity and the completion dot. Click to open. Existing.m4a should offer
   Transcribe. Opening clears the dot.
2. Click the drop area. In the open panel use ⇧⌘G with the printed Batch
   directory. Select all three files and Import. Reopen to inspect progress.
   Check Retry on 02 and both valid completions. Reimport 03 alone and
   check the first row and count. The reuse badge requires explicit
   Kasper cache confirmation from the API.
3. Inspect the local requests and results, then quit via the ellipsis menu
   when idle and stop only the test API.

```bash
grep -E 'POST /api/clips|GET /api/jobs' "$D/api.log"
curl -fsS "$api/recents" | .venv/bin/python -m json.tool
kill "$api_pid"
```

Use Finder as an intermediate step for Voice Memos. The destination reads
local audio URLs only. Promise-only drags are unsupported and a temporary
file must still exist when its turn in the queue arrives. Direct Voice
Memos drag failed during the [physical recheck](../EXPERIMENTS.md#phase-5-physical-recheck).
Use a disposable synthetic memo for any retest.

## Phase 3 MIDI delivery

Click a recording name or use ↑ and ↓ to select a ready take. The first
available result is selected by default. ⌘S opens Save As, ⌘R reveals the
named copy in Finder and Escape dismisses the popover. The row menu works
independently of selection. Drag the MIDI grip to copy the complete take.
A missing render still allows MIDI delivery. Refresh to replace a lost
export or Transcribe to repair a missing canonical MIDI.

Copies persist under `$PIANO_LAB_DATA/exports/<digest>/` (default
`.lab/exports`). The digest identifies the clip and exact default Kasper
result. The filename includes a short digest and gains a numeric suffix
if an existing copy has changed. Save As requires a location outside
the collection. It uses the system overwrite prompt.

### Reproduce with two same-name recordings

Use a fresh shell from the root with the app closed and port 18746 free.

```bash
set -e
./mac/build
codesign --verify mac/.build/Keyframe.app
D=$(mktemp -d)
export PIANO_LAB_DATA="$D/store"
mkdir "$D/store" "$D/A" "$D/B" "$D/Finder" "$D/Save"
./piano fixtures
.venv/bin/python -m uvicorn lab.api:app --host 127.0.0.1 --port 18746 > "$D/api.log" 2>&1 &
api_pid=$!
curl --retry 6 --retry-connrefused -fsS http://127.0.0.1:18746/api/health > "$D/health.json"
.venv/bin/python - "$D" <<'PY'
from pathlib import Path
import sys, time, httpx
root = Path(sys.argv[1])
api = httpx.Client(base_url="http://127.0.0.1:18746/api/", trust_env=False)
assert api.get("health").json() == dict(service="keyframe", api_major=1, ready=True,
    collection_id=(root/"store/collection_id").read_text().strip())
import subprocess
for folder, start in [("A", "49"), ("B", "24")]:
    take = root/folder/"Study.m4a"
    subprocess.run(["ffmpeg", "-loglevel", "error", "-ss", start, "-t", "6",
                    "-i", root/"store/suite/fluid-room.m4a", take], check=True)
    clip = api.post("clips", files={"file": (take.name, take.read_bytes())}).raise_for_status().json()["id"]
    job = api.post(f"clips/{clip}/run", json={"configs":{"kasper":{}}}).raise_for_status().json()["job"]
    while (status := api.get(f"jobs/{job}").raise_for_status().json())["status"] == "running":
        time.sleep(.4)
    assert status["status"] == "done", status
    result = status["results"]["kasper"]
    (root/folder/"expected.mid").write_bytes((root/"store/clips"/clip/"results"/result/"notes.mid").read_bytes())
PY
KEYFRAME_DELIVERY_FIXTURE="$D" swift test --package-path mac
open "$D/Finder"
open -n --env PIANO_LAB_DATA="$PIANO_LAB_DATA" mac/.build/Keyframe.app
echo "$D/Save"
```

1. Drag the 20-note handle into the empty Finder folder. Select the
   41-note row and save into Save. Repeat and cancel the overwrite.
   Reveal each named copy. Quit and relaunch with the same open command.
2. Check the paths and bytes below. Move a named copy aside and refresh.
   In this scratch store only, move a canonical notes.mid aside and refresh.
   Choose Transcribe on that row and compare the restored bytes again.
3. Test Logic and Bitwig separately in disposable empty arrangements,
   checking a new MIDI region and note count without starting playback.
   Quit the test app and stop only this API.

```bash
cmp "$D/B/expected.mid" "$D"/Finder/*.mid
cmp "$D/A/expected.mid" "$D"/Save/*.mid
shasum -a 256 "$D"/store/exports/*/*.mid "$D"/store/clips/*/results/*/notes.mid
kill "$api_pid"
```
