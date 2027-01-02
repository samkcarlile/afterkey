# AfterkeyKit

Internal Swift 6 package for macOS 15 on Apple Silicon. Run commands from
the checkout root. See [setup](../DEVELOPMENT.md#setup). After `./setup`,
`./afterkey prepare` exports missing ensemble members with verification,
compiles them and builds the Rust bridge. Run it again after changing assets.
The exporter uses an isolated Python target in the ignored Kasper cache.
The Swift app and CLI perform inference locally without Python.

## Quick loop

```sh
./afterkey test
./afterkey build-engine --test
./afterkey smoke
./piano fixtures
D=$(mktemp -d)
ffmpeg -v error -i .lab/suite/salamander.wav -ss 43 -t 6 "$D/repeats.wav"
./afterkey --library "$D/store" run "$D/repeats.wav" | tee "$D/run.jsonl"
```

The last JSON line for this single take should say `done`. The current
fixture produced 40 notes. With jq installed, continue in the same shell.

```sh
clip=$(tail -1 "$D/run.jsonl" | jq -r .clip)
a=$(tail -1 "$D/run.jsonl" | jq -r .version.result)
./afterkey --library "$D/store" notes "$clip" "$a" | jq '.notes[:4]'
./afterkey --library "$D/store" export "$clip" "$a" "$D/selection.mid" 0 5
./afterkey --library "$D/store" refresh "$clip" | tee "$D/second.jsonl"
b=$(tail -1 "$D/second.jsonl" | jq -r .version.result)
./afterkey --library "$D/store" compare "$clip" "$a" "$b"
```

Comparison pairs equal pitches in time order within 50 ms, once per
attack. Changes are B minus A in seconds and MIDI velocity units.
Agreement between model runs cannot establish accuracy. For complete
JAX comparisons see [the parity workflow](../adapters/kasper/README.md#complete-ensemble-comparison).

## Isolation and iteration

The CLI defaults to `.lab/native`. Use a separate empty directory per agent.
Leave the [Mac app library](../mac/Launch.md) and Python stores alone. Keep
logs, notes, audio and exports local. After building once, use
`./afterkey --skip-build --library "$D/store" jobs` for quick inspection
without waiting for SwiftPM. Omit `--skip-build` after source changes.
Use `AFTERKEY_COMPUTE=cpu` in restricted environments. Each compute plan
has its own revision. Bump revisions when changing inference or decoding.

## Job and result lifecycle

- `import FILE` copies original bytes by SHA-256 and creates inference and
  listening WAVs. Reimport the same bytes to restore a damaged recording.
  `submit CLIP` reuses the newest compatible result. `refresh CLIP` requests
  new inference. `run FILE...` combines import and submit, sharing loaded
  models until idle.
- Job commands emit newline-delimited JSON with `elapsedMS` since command
  execution began. In a batch, match `importing` to `submitted` or `error`
  by zero-based `index`. Match `submitted` to `job` by `id`. Duplicate clips
  share one job. Updates interleave during later imports. The CLI waits
  for every job and exits nonzero for any failed input, failed job or
  cancellation. Build diagnostics go to stderr.
- Check the terminal `stage` in events, `status` or `jobs`. Both `done` and
  `partial` provide a `version` with exportable MIDI. Only `done` confirms
  complete asset generation. Treat `message` as diagnostic text.
- `run`, `submit` and `refresh` accept `partial` as transcription success.
  `repair`, `retry` and `recover` exit nonzero if any job remains `partial`.
  Use `retry JOB` or `repair CLIP RESULT` to repair that version without
  inference. `retry JOB` also restarts failed or cancelled inference.
- One scheduler holds a writer lease per library. From another shell, use
  `jobs`, `status JOB` or `cancel JOB`. Cancellation is cooperative. A saved
  transcription survives cancellation during rendering. After a crash,
  `recover` resumes interrupted work. A changed engine requires explicit
  retry for unfinished inference.
- Use `list` and `history CLIP` for recording and version summaries. Inspect
  notes or export a specific clip/result pair. Selection times are
  recording-relative. Export refuses to overwrite an existing file.

For isolated storage benchmarks run `AFTERKEY_SCALE=1 ./afterkey test --filter historicalJobs`
and `AFTERKEY_SCALE=1 ./afterkey test --filter LibraryScalingTests` separately.
See [measurement details](../EXPERIMENTS.md#native-consolidation--january-1-2027).

Run `./smoke` for the research and web checks too. See [Mac checks](../mac/README.md)
for synthetic pasteboard delivery and offline playback while another result finishes.
