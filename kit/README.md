# AfterkeyKit

Internal Swift 6 package for macOS 15 on Apple Silicon. Run commands from
the checkout root. See [setup](../README.md#setup). After `./setup`,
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

The last JSON line should say `done`. The current synthetic fixture produced
40 notes. With jq installed, continue in the same shell.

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

- Default CLI library is `.lab/native`. Use a separate empty directory
  per agent. The Mac app uses a separate [native library](../mac/Launch.md).
  Never point a native library at an existing Python store. Keep private
  logs, notes, recordings, renders, exports and test data local.
- `import FILE` copies original bytes by SHA-256 and creates separate
  inference and level-matched listening WAVs. `submit CLIP` runs the
  imported clip, reusing the latest complete matching revision.
  `run FILE...` combines both operations. Queued takes share loaded models
  until the queue empties. A bad file does not stop the remaining takes. `refresh CLIP` makes a new version.
  `list`, `history CLIP`, `jobs` and `status JOB` inspect the library.
- Job commands stay attached and emit newline-delimited JSON snapshots.
  Inspect the job from a second shell or issue `cancel JOB` there. Cancellation
  is cooperative at window and render boundaries. `retry JOB` creates a new
  job for a failed or cancelled attempt. After a crash, `recover` reconciles
  published versions and restarts interrupted jobs. Changed engines require
  an explicit retry. One scheduler holds a writer lease per library.
- A terminal failure or argument error exits nonzero. Build diagnostics go
  to stderr. After building once, use `./afterkey --skip-build --library "$D/store" jobs`
  for quick inspection without waiting for SwiftPM. Omit `--skip-build` after
  source edits to rebuild. Use `AFTERKEY_COMPUTE=cpu` when
  restricted environments cannot run automatic Core ML. Each compute plan
  has its own revision. Bump revisions when changing inference or decoding.
- The kit keeps source audio, notes, MIDI and piano WAVs in the library.
  Publication renames a complete staged directory into place. Export and
  playback always take a specific clip/result pair. The CLI refuses to
  replace an existing MIDI export. Selection times are recording-relative.

Run `./smoke` for the research and web checks too. See [Mac checks](../mac/README.md)
for synthetic pasteboard delivery and offline playback while another result finishes.
