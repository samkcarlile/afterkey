# Transkun experiments • 2026-12-31, Chicago

One 78-second synthetic sequence, 343 notes, rendered twice with each piano. Each room version combines reverb, microphone filtering, noise, saturation and lossy encoding. All four clips use identical reference notes. Treat the four conditions as paired stress tests. They provide no estimate of the absolute accuracy on phone recordings.

The [adapter notes](README.md) describe checkpoint provenance, timing, runtime and the custom decoder experiment. All runs use 16-second windows, an 8-second hop, six CPU threads and upstream incomplete-event merging. Only the checkpoint and interval bias change. A bias of +1 rewards each note interval before Viterbi. A bias of -1 penalizes each. No additional note filtering or pedal extension was applied.

## Findings

| Run | Precision | Recall | F1 | Phantoms | Misses | Octave substitutions | Exact chords /100 | Repeats /148 | Offset F1 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| noext | 0.9879 | 0.9504 | 0.9688 | 16 | 68 | 1 | 56 | 148 | 0.6389 |
| aug | 0.9871 | 0.9461 | 0.9661 | 17 | 74 | 1 | 49 | 148 | 0.8545 |
| base | 0.8719 | 0.9475 | 0.9081 | 191 | 72 | 1 | 40 | 147 | 0.7363 |
| aug +1 | 0.9790 | 0.9526 | 0.9656 | 28 | 65 | 3 | 54 | 148 | 0.8511 |
| aug -1 | 0.9946 | 0.9380 | 0.9655 | 7 | 85 | 0 | 51 | 148 | 0.8575 |

Precision, recall and F1 pool the 1,372 reference events using a 50 ms onset window and exact pitch. An exact chord requires all pitches and no extra onsets nearby. Repeats count matched attacks of the same pitch within 500 ms. Offset F1 additionally requires a release within 50 ms or 20% of duration, whichever is larger. The reference describes note lengths supplied to the renderer. There are no separate pedal labels here, so this measure cannot distinguish physical key release from sustained sound.

| Run | Fluid room | Fluid clean | Salamander room | Salamander clean | Quiet section misses |
| --- | --- | --- | --- | --- | --- |
| noext | 0.9717 | 0.9747 | 0.9508 | 0.9778 | 40 |
| aug | 0.9672 | 0.9671 | 0.9521 | 0.9780 | 40 |
| base | 0.8755 | 0.9284 | 0.8989 | 0.9304 | 34 |
| aug +1 | 0.9646 | 0.9717 | 0.9525 | 0.9737 | 38 |
| aug -1 | 0.9608 | 0.9684 | 0.9547 | 0.9778 | 45 |

The first four numeric columns are per-clip note F1. The final column totals all misses between 49 and 57 seconds across the four renders.

- The key-release model (noext) recovered seven more complete chords than its pedal-extended parent (aug). It also had slightly higher pooled onset F1. Aug improved offset F1 by 0.2156 on these sustained renders. Their ordering depends on timbre and scoring criterion.
- Base introduced 191 phantoms. Its false positives spanned every section, including 41 in the single-note section and 38 during sustain. The two augmented checkpoints produced zero errors during sustain.
- The quiet-inner section accounted for 40 of 68 misses on noext. At 49.40, 50.28 and 51.16 seconds on clean Fluid, both augmented checkpoints omitted both quiet inner voices while detecting the octave bass and melody. This is visible on the 49–53 second comparison plot generated below.
- On the degraded Salamander clip, both augmented checkpoints found every repeated MIDI 61 attack. Noext added MIDI 73 at about 44.00, 44.60, 44.75 and 45.50 seconds where the spectrum shows a strong second harmonic. Aug avoided all four. Octave substitutions count a wrong octave replacing a missed note. These four extras are phantoms because the correct pitch was also detected.

**Recommendation.** Start with noext and the reference decoder for the stated pitch and voicing priorities. Compare aug on a second pass if the first render sounds clipped. On aug, +1 recovered nine attacks but introduced eleven extra phantoms. A bias of -1 cut phantoms from 17 to 7 while missing eleven more attacks. Neither improved pooled F1. The small differences among augmented models need independent, manually checked passages before drawing conclusions about real acoustic recordings.

## Reproduction

From the repository root after setup, use the following commands. Reports and per-clip JSON are in the run paths printed by the CLI. Replace the timestamped paths with your own outputs when rerunning. Use the full clip for inference and zoom afterward to preserve the exact segment context.

```sh
.venv/bin/python -m lab bench --models transkun --label noext
.venv/bin/python -m lab bench --models transkun --config '{"transkun":{"checkpoint":"aug"}}' --label transkun-aug
.venv/bin/python -m lab bench --models transkun --config '{"transkun":{"checkpoint":"base"}}' --label transkun-base
.venv/bin/python -m lab bench --models transkun --config '{"transkun":{"checkpoint":"aug","interval_bias":1}}' --label transkun-augplus
.venv/bin/python -m lab bench --models transkun --config '{"transkun":{"checkpoint":"aug","interval_bias":-1}}' --label transkun-augminus

A=.lab/runs/20270101T002710742392Z-noext
B=.lab/runs/20270101T002715249262Z-transkun-aug
.venv/bin/python -m lab compare "$A" "$B"
.venv/bin/python -m lab plot "$A/054d2b8c9390411876ad" --other "$B/054d2b8c9390411876ad" --start 49 --end 53
.venv/bin/python -m lab plot "$A/1f91a94d09dde073bc48" --other "$B/1f91a94d09dde073bc48" --start 43 --end 46
```

| Run | Directory in `.lab/runs/` | Inference s | Batch s | Peak RSS MB |
| --- | --- | --- | --- | --- |
| noext | `20270101T002710742392Z-noext` | 59.1 | 60.8 | 2044 |
| aug | `20270101T002715249262Z-transkun-aug` | 59.9 | 61.5 | 2052 |
| base | `20270101T002819188006Z-transkun-base` | 50.2 | 51.7 | 1907 |
| aug +1 | `20270101T002913047559Z-transkun-augplus` | 48.2 | 49.5 | 2075 |
| aug -1 | `20270101T003004529694Z-transkun-augminus` | 46.3 | 47.7 | 2061 |

Batch wall time includes load and all four transcriptions. RSS is peak sampled worker usage, in decimal MB. Other model runs overlapped some batches. These measurements establish feasibility on this M4 Pro. They do not isolate speed differences between checkpoints.
