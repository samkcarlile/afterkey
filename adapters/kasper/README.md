# Kasper audio-to-midi

From the repository root, run `adapters/kasper/setup.sh` with uv, Rust/Cargo, a working native toolchain, ffmpeg, git and curl. This installs the Python 3.12 inference dependencies and builds upstream's Rust plugin in a separate environment. No training dependencies or remote inference services are required. The archive is SHA-256 checked on setup. Keep the ignored checkout and weights unchanged. I found no top-level license file in the pinned checkout, so review upstream permissions before redistributing anything.

## Which weights are running?

The latest [GitHub release](https://github.com/kasper0406/audio-to-midi/releases/tag/v0.7.0) checked on December 31, 2026 was v0.7.0. Its two assets are a single model and a stacked ensemble. We download only the latter. Its first member (s42, Muon) is also the primary checkpoint according to the release. Its second member is s137, NorMuon. The release reports 98.86% vs 98.95% onset F1 on MAESTRO for primary vs ensemble, and 98.50% vs 98.64% on its simulated iPhone AAC test. These are author-reported figures, with no implication of accuracy on personal recordings. The authors also report a small ensemble regression on their far-field/noise aggregate. Evaluate each condition separately. The [training description](https://github.com/kasper0406/audio-to-midi/blob/c0c014d4bdaf9e30be8c53671386aefab2c9cb92/README.md#L67) lists both Salamander and FluidR3 among its synthetic voices. This lab uses related timbres with different rendering, so the fixtures cannot demonstrate generalization to unfamiliar pianos.

The release warns that passing this archive to its CLI selects only member zero. Pinned [upstream infer.py](https://github.com/kasper0406/audio-to-midi/blob/c0c014d4bdaf9e30be8c53671386aefab2c9cb92/infer.py) has since added an all-member helper. The lower-level loader still defaults to member zero. Our adapter explicitly loads both EMA members at step 150000, checks the count, predicts separately on JAX CPU FP32 and averages the two stitched probability arrays before decoding, as described in the release. No voting or merging of MIDI events. Member-only experiments select the matching array.

Upstream Rust audio loading normalizes RMS, resamples to 16 kHz and duplicates mono to stereo. Five-second windows use a 0.5 s overlap by default. Batch size 1 limits peak memory and keeps JIT shapes constant. Seven heads are preserved, 531 columns at 50 fps. Channel layout follows [labels.py](https://github.com/kasper0406/audio-to-midi/blob/c0c014d4bdaf9e30be8c53671386aefab2c9cb92/labels.py). The lab passes an `inference_revision` in each worker request, derived from `probabilities.py`, `requirements.txt` and the release pins in `assets.json`. Use the lab entry points to supply that required field and verify the upstream checkout and extracted checkpoint. Each array key also includes the normalized input, member and overlap. A change to decoder code or thresholds can reuse those frames without loading JAX.

Afterkey keeps the internal worker key `KEYFRAME_PROBABILITIES` because changing `probabilities.py` invalidates existing inference caches. The lab sets this variable to the collection’s private probability cache. This is `.lab/cache/probabilities` for checkout benchmarks, `$PIANO_LAB_DATA/cache/probabilities` for disposable stores, and `~/Library/Caches/Afterkey/probabilities` for the activated library. Keep each `.npy` with its matching `.sha256` file. The worker verifies the whole file and key, frame count, shape, data type and probability range before reuse. A damaged, interrupted or unverified pair is replaced on the next request for those frames. A saved transcription hit skips the worker altogether. Retain the arrays if you want to audit an old run. Audio-derived caches need the same privacy protections as recordings.

For cold frame inference, point `PIANO_LAB_DATA` at a fresh temporary directory and run the synthetic benchmark with `--refresh`. The adapter’s own `.cache` still holds shared JAX compilation artifacts, Cargo downloads and possibly legacy arrays. A cold frame run can still reuse JIT compilation.

## Reproduce and audit

```sh
./piano bench --models kasper --label kasper-base
./piano bench --models kasper --config '{"kasper":{"checkpoint":"s137"}}' --label kasper-s137
./piano bench --models kasper --config '{"kasper":{"onset_threshold":0.3}}' --label kasper-on30
./piano bench --models kasper --config '{"kasper":{"finger_release":true}}' --label kasper-keys
for f in .lab/runs/*-kasper-base/*/kasper.json; do
    adapters/kasper/.venv/bin/python adapters/kasper/verify.py "$f"
done
```

The verifier reloads each raw array, requires distinct finite predictions, checks individual and combined SHA-256 digests and reproduces every event from the arithmetic mean. Run it on an ensemble case, including a cached one. In a local three-note smoke chord (60, 66, 72), all pitches matched, and the two members differed by up to 0.350904 probability. A separate 78.019 s synthetic fluid-room AAC run had 3,901 frames and 335 ensemble events, compared with 333 for s42 and 334 for s137. The largest absolute probability difference was 0.978792. Both the Python and Rust decoders yielded identical pitch and onset sequences on this case. The first JAX invocation including font scan and compilation can take tens of seconds. After JIT caching, a fresh four-clip batch (312 s of audio) took 65.48 s wall time and 2.11 GB peak worker RSS, including the first 25.27 s case and subsequent 12.45–13.56 s cases. Check `members[].cached` and the outer lab cache flag before comparing timings.

See `options.json` for the full acoustic preset. Use `checkpoint` values `ensemble`, `s42`, `s137`, and `decoder` values `rust` (release benchmark backend) or `python` (reference infer.py backend). Change `overlap` in 0.02 s steps. Higher `onset_threshold` can trade recall for precision. `min_gap_frames` affects same-pitch reattacks. The frame, offset and pedal thresholds influence durations. `finger_release=true` selects the calibrated key-up preset before applying explicit overrides (offset 0.15, frame 0.30, gap 1, no pedal extension or frame confirmation). The default decodes acoustic, sustain-extended durations. The lab exports notes only. Pedal probabilities are retained for analysis.

## Core ML investigation

The release ships no Core ML package. [Upstream export.py](https://github.com/kasper0406/audio-to-midi/blob/c0c014d4bdaf9e30be8c53671386aefab2c9cb92/export.py) takes one member at a time. Omitting the selector exports only s42 and emits a warning. Its path is JAX → StableHLO → MIL → mlProgram (iOS 18 target), with a fixed stereo window of 80,000 samples per channel. Exporting two packages alone does not perform the ensemble reduction. A future runtime would need to stitch the seven heads, respect the key-frame/key-offset channel order, average probabilities and run the same decoder. The current lab always uses JAX. The upstream FP16 checks on Linux did not verify native macOS prediction.

Optional isolated export check, run from `adapters/kasper` after setup. This adds packages to an ignored target directory without changing the inference environment. Leave native verification enabled so the exporter compares its two test signals against JAX and rejects nonfinite or mismatched outputs.

```sh
UV_CACHE_DIR="$PWD/../../.uv-cache" uv pip install --python .venv/bin/python --target .cache/coreml --no-deps \
  cattrs==26.2.1 coremltools==9.0 mpmath==1.3.0 pyaml==26.7.0 \
  stablehlo-coreml==0.1.7 sympy==1.14.0 tqdm==4.70.2
for i in 0 1; do
    if [ "$i" = 0 ]; then member=s42; else member=s137; fi
    PYTHONPATH="$PWD/.cache/coreml" MPLBACKEND=Agg MPLCONFIGDIR="$PWD/.cache/mpl" \
    XDG_CACHE_HOME="$PWD/.cache" JAX_PLATFORMS=cpu .venv/bin/python -u upstream/export.py \
      --checkpoint "$PWD/weights/audio_to_midi_checkpoints_v0.7.0_ensemble" \
      --ensemble-member "$i" --output "$PWD/.cache/$member.mlpackage" --no-plot || break
done
```

### Local Core ML result

On this M4 Pro (macOS 15.8.3), the s42 export completed with native access and is available locally as `.cache/s42.mlpackage`. The default compute plan in the restricted sandbox failed with error −5, reproducible even with a single ReLU. Repeating upstream's exporter outside the sandbox succeeded and passed its seven-head parity check on loud synthetic stereo and silence. On loud stereo, maximum absolute errors were 0.0022 for onsets, 0.0176 for frames and 0.0230 for key frames. The largest silence error was 0.0006 for pedal. Device assignment was not measured.

As an additional local test, CPU-only Core ML ran inside the sandbox. For each of the four synthetic benchmark files I used `modelutil.load_full_audio(path, 16000)[:, :80000].astype(np.float16)` with `ct.models.MLModel(package, compute_units=ct.ComputeUnit.CPU_ONLY).predict({"samples": x})["onset"][:225]`. I compared these first 4.5 seconds before window overlap with the s42 JAX array `[:225, :88]`. Maximum absolute onset difference across the four tests was 0.001304 and zero threshold decisions at 0.4 changed. This small check covers only s42 and a few windows. The full-take comparison below extends that check.

### Complete ensemble comparison

From the checkout root after exporting both members, use a fresh Kasper run
in the local lab. Accelerated prediction needs native Core ML access. Keep
the commands in the same shell and use the exact run path from the benchmark.

```sh
./piano bench --suite all --models kasper --label kit-reference
RUN=$(ls -dt .lab/runs/*-kit-reference | head -1)
adapters/kasper/.venv/bin/python adapters/kasper/coreml_compare.py "$RUN"
.venv/bin/python adapters/kasper/coreml_review.py "$RUN"
```

Use a current default Kasper run with intact probability arrays in
`.lab/cache/probabilities`. Both scripts accept several runs. Add
`--cpu-only` to both for the slower CPU comparison. The default uses
`ComputeUnit.ALL`. The first script verifies the recorded two-member JAX
mean and decoded events, then uses the same canonical audio, upstream
stitching, tail trimming and acoustic Rust decoder for Core ML. Its timing
covers windowing, prediction and stitching. The second script uses the
lab environment for scoring and MIDI.

Outputs are private in `.lab/ensemble/RUN` (CPU in `.lab/ensemble-cpu/RUN`).
The comparison creates a new directory to avoid mixing runs. Each case
contains both MIDI files and Core ML notes. Find framewise onset threshold
disagreements in `coreml.json` under `onset_crossings`. Review `summary.json` for
50 ms one-to-one pitch/onset agreement, maximum changes and synthetic
reference scores where available. A missing or extra attack, at least
10 ms onset or release movement, or at least four velocity steps triggers
a five-second `listen-*` excerpt with original WAV, both cropped MIDI files
and `change.json` with a relative listening cue. These are review flags,
not automatic rejection criteria. Never commit private excerpts or predictions.
