# Afterkey

Use the root shell wrappers. They resolve paths relative to this checkout. Never upload recordings or raw predictions, commit private paths or run network services on public interfaces. See README for setup. The local machine is Apple Silicon. The two adapter Python environments are intentionally distinct from each other and the API. Avoid changing the ignored upstream trees. Keep a record of experiments in EXPERIMENTS.md, with private work in .lab instead.

## Commit as you work

Commit locally at meaningful milestones, such as the end of a phase, once relevant checks pass. Group related changes, tests and documentation together. Avoid saving an entire multiphase plan for one final commit. Review the staged diff and keep unrelated user changes out. Push or publish only when explicitly requested.

## Native development first

The production app and agent CLI use AfterkeyKit directly. Start with the
[CLI loop](kit/README.md) and [architecture](docs/afterkeykit-design.md).
Use a fresh `--library "$(mktemp -d)"` for experiments. Never test against
Application Support, an installed app or a personal library.

```sh
./afterkey test                       # Swift SDK, no Core ML inference
./afterkey test --filter renderFailure
./afterkey build-engine --test         # Rust bridge
AFTERKEY_COMPUTE=cpu ./afterkey smoke # isolated full ensemble CLI lifecycle
swift test --package-path mac         # app state, delivery and interaction
```

Use `./afterkey prepare` after setup or model changes. Use automatic compute
for normal performance comparisons. CPU is a fallback for restricted processes.
For repeated CLI probes after building, use `./afterkey --skip-build --library "$D" ...`.
Keep engine revisions and musical settings fixed during storage or client work.
See [Mac checks](mac/README.md) and [local packaging](mac/Beta.md).
Keep distribution local.

## Python research and workbench

The following commands use a separate library. Keep Python, JAX and Transkun
as reference implementations. The React app still talks to the local Python API.
Set `PIANO_LAB_DATA` to an isolated directory for synthetic checks.


```bash
./piano models
.venv/bin/python -m pytest -q
./smoke                     # also runs Ruff, Bun tests, Biome, typecheck and build
./smoke --models            # also exercises both workers on a six-second repeat passage
./dev                       # Vite 5173 and local API 18746
```

Read web/AGENTS.md and its HeroUI skill before UI changes. Use a named agent-browser session, a synthetic clip and the commands there. Check **Loop 5s**, play and switch 1 → 2 → 3 across a wrap. Check that the clock advances modulo 5 s, that the timeline follows it and that the selection exports an MThd file. Inspect a 1440×900 screenshot and a narrower viewport. Avoid real material in screenshots. Close your own browser session only.

## Benchmark and investigate

```bash
./piano fixtures            # deterministic regeneration, also automatic on bench
./piano bench --label current
./piano bench --models kasper --config '{"kasper":{"onset_threshold":0.3}}' --label threshold30
./piano bench --models transkun --config '{"transkun":{"checkpoint":"aug"}}' --label aug
./piano bench --suite kite --label validation
./piano bench --suite all --label comprehensive
./piano bench --condition 'fluid-room.m4a' --start 49 --end 54 --label quick
```

Every run prints its directory on the last line. Use exact paths or assign the following variables just after the relevant commands.

```bash
RUN=$(ls -dt .lab/runs/*-current | head -1)
ALT=$(ls -dt .lab/runs/*-threshold30 | head -1)
./piano summary "$RUN" --combine
./piano compare baselines/v1 "$RUN"
./piano compare "$RUN" "$ALT"
./piano failures "$RUN" > .lab/windows.jsonl
head -1 .lab/windows.jsonl
ID=$(basename "$(.venv/bin/python -c 'import json;print(json.loads(open(".lab/windows.jsonl").readline())["case"])')")
./piano plot "$RUN/$ID" --start 49 --end 54 --other "$ALT/$ID"
./piano extract "$RUN/$ID" .lab/repro-example --start 49 --end 54
adapters/kasper/.venv/bin/python adapters/kasper/verify.py "$RUN/$ID/kasper.json"
```

Set times to the window from failures. Extract writes a new directory with WAV and per-track MIDI. Plot inspects the original complete run. Transcribing a cropped excerpt can change boundary predictions. Each case includes immutable note JSON, MIDI, reference if available and a link by ID to .lab/clips/ID/results/RESULT_ID/{piano.wav,notes.mid,result.json}. report.json records versions, CLI args, worker timings, configuration, reference hash, per-note matching indices and metrics. Compare requires identical clip IDs and references. Positive deltas are after minus before. baselines/v1 is the curated four-condition default report with machine paths, source tags and pair lists omitted. Use the same FFmpeg version when checking hashes. Rebaseline only after reviewing differences. Inspect false notes, missed quiet voices, exact chord counts, repeat recall and each condition before declaring improvement.

## Personal evaluation

```bash
./piano inspect /absolute/path/take.m4a
./piano import /absolute/path/take.m4a --start 20 --end 50
./piano run /absolute/path/take.m4a --start 20 --end 50 --label take
./piano run /absolute/path/take.m4a --reference /absolute/path/corrected.mid --label reviewed
./piano render /absolute/path/corrected.mid .lab/listen.wav
```

Reference MIDI or JSON uses full-source seconds, even if --start is set. JSON is an object with a notes array of {pitch,start,end,velocity} and optional sections mapping names to [start,end]. MIDI tempo maps are respected, CCs ignored. For an excerpt-only reference use an exported excerpt WAV as input. Personal clips are marked real. Annotations in .lab/clips/ID/annotations.json are partial observations. Never use unreviewed notes as labels. Without a reference, plot uses the first model as the comparison anchor and compare reports agreement with the earlier run. Neither is accuracy.

## Programmatic entry points

```python
from pathlib import Path
from lab.core import experiment, prepare, truth, run
from lab.plot import visualize

clip = prepare(Path("take.m4a"), start=20, end=50)
root = experiment([clip], {"kasper": {}, "transkun": {"checkpoint": "aug"}},
                  refs={clip["id"]: truth("corrected.mid", clip)}, label="reviewed")
visualize(root / clip["id"], 2, 7)
```

Use run([clip], model, config) for the same cached inference and rendering as the API. For an existing UI clip, read it with lab.core.load from .lab/clips/ID/clip.json. Original bytes are content-addressed under .lab/sources. Cached worker outputs under .lab/cache are keyed by canonical WAV, adapter files and requested overrides. --refresh reruns the worker. Kasper additionally caches frame probabilities for decoder sweeps. Follow adapters/kasper/README.md for cold timing. Check cached flags before drawing speed conclusions. Do not launch duplicate jobs on the same audio/configuration. Keep experimental reconciliation separate from worker predictions. See lab/review.py for a minimal example.

### Revisit imported recordings

Use `./piano clips` to find local IDs. Run `./piano stored ID1 ID2 --label personal` to benchmark both defaults on existing imports, reusing web results. Add --config with the same JSON used by bench to try overrides. `./piano disagreements RUN` emits one JSON line per clip, with 50 ms agreement and five-second windows ranked by the number of unmatched attacks. For material without a reference use this command in place of summary or failures. The last window can be shorter. Refresh the workbench after CLI processing to see new results.

For a direct listening link use `http://127.0.0.1:5173/?clip=ID&start=85&end=90` with valid clip-relative seconds. This loads the clip's default results and enables looping without autoplay. Keep personal IDs out of shared reports. Browser checks can inspect `document.querySelector(".time").textContent` using agent-browser eval during playback. A locator that waits for static text can stall while the timecode updates continuously.
