# Local transcription contract

Use `./piano` or the loopback API. Both enter `lab.pipeline.run`. One process
lock per collection covers cache lookup, worker execution and publication.
The API environment never imports the adapter dependencies.

## Batch boundary

The launcher invokes each adapter’s own `.venv/bin/python worker.py REQUEST`
in the checkout. The local JSON request contains a `config` object with
requested overrides, an `inference_revision` string and a nonempty `jobs`
array. Each job gives a canonical mono 44.1 kHz PCM16 WAV path in `audio`
and a private staging path in `output`. All jobs use the same settings.
Only the launcher creates these paths. Keep requests, logs and predictions
private.

On success the worker exits zero and atomically publishes one JSON object per
job. Required fields are a nonempty `version`, effective `config`, nonnegative
finite `seconds` and `notes`. Each note has integer piano pitch 21–108,
integer velocity 0–127 and finite clip-relative seconds with
`0 <= start < end`. Workers may include additional statistics and evidence
such as member checksums. The launcher owns IDs, fingerprints, cache status
and rendering. An invalid response fails the job and releases the reservation.
An unavailable listening render leaves notes and MIDI usable.

## How to explain reuse

- Each saved document stores its requested overrides, resolved settings,
  model version and fingerprint. New worker profiles include `stages` with
  the upstream commit and stage fingerprints. The job response reports
  actual inference reuse by model in `cached`. A saved manifest records the
  original publication and does not change on a cache hit.
- The decoded result key covers the canonical WAV digest, model, overrides
  and model fingerprint. A refreshed interpretation with different notes gets
  another version ID. Saved documents take precedence over disposable
  predictions. Cache profiles bind the raw digest to the expected key.
- Kasper’s frame revision covers the predictor and preprocessing module,
  dependencies and pinned model assets. Member keys also include normalized
  audio, member and overlap. The decoder and defaults affect the decoded key.
  Threshold sweeps reuse frames. Inspect `members[].cached` separately from
  outer cache reuse. A missing or invalid checksum, header, shape or value
  causes that member to be recomputed on the next worker invocation.
- Transkun has one inference and decoding stage. Its key includes the selected
  checkpoint and configuration pins, upstream commit, locked dependencies,
  worker and defaults. A checkpoint switch requires a new run.
- Listening audio uses a separate fingerprint for audio code and Salamander
  sample pins. Rebuild it from the selected version without running a model.
  Adapter tests, setup scripts, diagnostic code and documentation do not
  contribute to the worker fingerprints.

## Upgrade check

Back up the [library and selection marker](../README.md#library-migration).
After setup, run `./mac/doctor`. Check failed environment, source, weight
and cache rows individually. Preserve unexpected upstream edits before
repairing the checkout. Changing weights requires updating the matching pin.
Unpinned modifications fail verification before new inference.

Use a fresh disposable directory for regression work.

```sh
export PIANO_LAB_DATA="$(mktemp -d)"
./smoke
adapters/kasper/.venv/bin/python -B adapters/kasper/test_options.py
adapters/transkun/.venv/bin/python -B adapters/transkun/test_options.py
./piano bench --label upgrade
./piano compare baselines/v1 "$PIANO_LAB_DATA"/runs/*-upgrade
```

Review each condition, chord and repeat count, misses and false notes.
Use the same FFmpeg version when comparing reference identities.
Verify a saved version link and MIDI export after restarting. The isolated
migration and history tests cover cache eviction without touching live data.
