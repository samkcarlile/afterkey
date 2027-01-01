# Experiment log

## 2027-01-01 · Keyframe Phase 4

[Native reproduction and controls](mac/Audition.md). Built and verified the signed debug bundle. Used the isolated Phase 3 pair of same-name AAC excerpts with 20 and 41 Kasper notes. All 17 Swift tests passed with the fixture. Normal runs skip the two API tests. Isolated smoke passed with 12 Python passes, one opt-in skip, a Starlette deprecation warning, seven Bun passes, Ruff, Biome, typecheck and build.

- **Timing and routing.** AVAudioEngine manual rendering at 44,100 Hz in 256-frame blocks (5.805 ms). Opposite signs and distinct attack offsets on two mono streams. Across 128 periods of 4,096 frames and 127 gain switches, every selected attack was at its expected frame (maximum error 0, no drift). Checked the ramp through zero and selected polarity after 1,536 frames. Five non-block-aligned seeks hit the expected attack. The next 512 samples after pause and EOF were zero. Stop rejected render and replay.
- **Integrated path.** The fixture test used the verified API, exact recent result IDs, canceled load, shortcuts, pause used by drag, selection replacement, collapse and reopen. The playhead advanced by 4,096 frames after an offline pull. The paused graph returned 512 zeros. Only the expanded take retains notes and file handles. WAV downloads stream to temporary files unlinked after opening. Clip detail JSON still includes other results during decode.
- **Native inspection.** A temporary accessory build opened the popover and posted local key events. Only scratch WAVs were replaced with equal-length zeros for device output, then restored before the final fixture run. Inspected synthetic hosting-view captures with forced Aqua and Dark Aqua and a system window background. Down selected the 41-note take, Right sought one second, Space played, and 2 switched to MIDI. The clock moved from 1.552 to 2.245 s and the cursor advanced. Up stopped the old player and selected the 20-note take paused on Original. Escape while playing released the graph. After the close animation, reopening restored 0.363855 s paused. The termination callback stopped a playing graph. Held references reported inactive after row change, close and quit.
- **Memory.** Sampled process resident size via mach_task_basic_info, 53,408 KiB before expansion and 77,920 / 78,064 / 77,888 KiB after 10 / 20 / 30 alternating loads following captures. No sustained growth in this short run. Long takes, physical device changes, live VoiceOver and physical drag during playback remain unverified.

## 2026-12-31 · Synthetic v1 · M4 Pro, macOS 15.8.3, Python 3.12.9, FFmpeg 8.1.2

**Decision** Start with Kasper v0.7.0 ensemble, 0.5 s overlap, Rust acoustic preset, onset 0.4. Compare with Transkun V2 noext, segment 16 s, hop 8 s, bias 0. Try V2 aug if key releases sound unnaturally short. Keep individual predictions available. No automated cross-model merge.

The [Kasper training recipe](https://github.com/kasper0406/audio-to-midi/blob/c0c014d4bdaf9e30be8c53671386aefab2c9cb92/README.md#L67) names both primary instrument families. The event patterns here are new. Treat this as a regression suite. Similar samples, limited variability and shared MIDI across variants weaken any inference about other pianos. None of these numbers measure the user's recordings.

### Protocol

Run `./piano bench` and `./piano summary RUN --combine`. [Stored baseline](baselines/v1/report.json) has per-condition metrics. One 78-second, 343-attack sequence is rendered on each piano, dry and with one fixed degradation chain. Eight time blocks cover all 88 keys (0–29), close voicings/inversions and jazz chords (29–37), arpeggios (37–43), fast repeated keys and trills (43–49), independent hands and quiet inner voices (49–57), overlapping sustained tones (57–64), rubato (64–72) and octave ambiguity (72–78). Sustained durations are written as notes. There is no separate pedal reference. Effects include a seeded decaying impulse response, 105 Hz–7.6 kHz bandpass, noise, soft compression and mono 64 kbps AAC. These are simple stressors, with no attempt to match a particular room or phone. Playback gain changes are downstream of inference.

Exact pitch, maximum-cardinality one-to-one matching within 50 ms, minimum summed timing error to break ties. F1 is pooled across events, with additional tolerances of 10, 25 and 100 ms. A correct offset also needs error ≤ max(50 ms, 20% of reference duration). Repeats count same-key attacks within 500 ms of the previous attack. Exact chords require every note of a 3+ attack group starting within 35 ms of the first attack and no unmatched attack in that window ±50 ms. Octave substitutions pair an unmatched attack with a missed note ±12 semitones. Extra octaves over correctly detected pitches are recorded separately in extra_octave_ids. Density uses reference notes sounding 5 ms after onset. Treat these as operational measures, especially for rolled chords.

### Primary results

| Source | Kasper F1 | Miss / extra | Exact chords | Transkun F1 | Miss / extra | Exact chords |
|---|---:|---:|---:|---:|---:|---:|
| Fluid clean | 99.27% | 5 / 0 | 21/25 | 97.47% | 15 / 2 | 16/25 |
| Fluid room | 98.82% | 8 / 0 | 19/25 | 97.17% | 17 / 2 | 16/25 |
| Salamander clean | 99.27% | 5 / 0 | 20/25 | 97.78% | 12 / 3 | 15/25 |
| Salamander room | 98.67% | 8 / 1 | 17/25 | 95.08% | 24 / 9 | 9/25 |
| **Pooled** | **99.01%** | **26 / 1** | **77/100** | **96.88%** | **68 / 16** | **56/100** |

Kasper precision/recall 99.93/98.10%, Transkun 98.79/95.04%. Both found 148/148 repeated attacks. At 10 ms the scores fall to 96.87% and 95.77%. Both reach their 50 ms score already at 25 ms. Mean per-condition offset F1 was 88.49% vs 63.87%. The latter reflects the deliberate noext key-release convention in part. Averaging 312 s of audio per batch, observed wall time including startup was 65.48 s for JAX (JIT cache available, 2.11 GB peak sampled worker RSS) and 60.77 s for Transkun (2.04 GB). Concurrent experiments affected timings. Benchmarks use CPU and the RSS sample excludes other processes. Cached reports preserve the original timings.

**Failure inspection** Run `./piano failures RUN` then `./piano plot RUN/badce52b568e8495785c --start 49 --end 54`. On Fluid room both models missed MIDI 58 and 63 at 50.28 s under a much louder melody. The quiet-inner section accounts for 14/26 Kasper misses and 40/68 Transkun misses. Dense voicings account for another 10 and 15. On Salamander room at 43–46 s, Transkun added four MIDI 73 attacks above correctly detected 61s. Check `RUN/1f91a94d09dde073bc48`. All 15 of Transkun's non-substitution extras co-occur with a correct pitch an octave away. The other extra pairs with a missed note. These patterns warrant listening for harmonic confusions on actual material.

### Controlled sweeps on the primary suite

Each row changes one parameter with `--models MODEL --config '{"MODEL":{"parameter":value}}'`. All Kasper variants reused the same verified frame cache. [Kasper implementation and Core ML check](adapters/kasper/README.md) and [Transkun variants](adapters/transkun/experiments.md) give the checkpoint details.

| Setting | F1 | Miss / extra | Exact chords /100 |
|---|---:|---:|---:|
| Kasper s42 | 98.57% | 31 / 8 | 71 |
| Kasper s137 | 98.90% | 30 / 0 | 75 |
| Ensemble onset 0.2 | 98.79% | 23 / 10 | 78 |
| Ensemble onset 0.3 | 99.01% | 24 / 3 | 78 |
| Ensemble onset 0.4 | 99.01% | 26 / 1 | 77 |
| Ensemble onset 0.5 | 98.75% | 34 / 0 | 72 |
| Ensemble onset 0.6 | 98.45% | 42 / 0 | 69 |
| Transkun base | 90.81% | 72 / 191 | 40 |
| Transkun aug | 96.61% | 74 / 17 | 49 |
| Transkun noext bias +1 | 96.87% | 58 / 27 | 58 |
| Transkun noext bias −1 | 96.56% | 81 / 11 | 50 |

0.3 recovered two Salamander notes but added two Fluid ghosts. Keep 0.4 as the conservative starting point. The finger_release preset preserved onset counts but lowered mean offset F1 to 62.81%. Transkun aug increased offset F1 to 85.43%. Neither sign of interval bias gave consistent gains. A simple union (Kasper timing on shared pitches) recovered six notes and added sixteen ghosts, F1 98.65%. Intersection removed one ghost at the cost of 48 more misses, F1 97.23%.

### Third piano after choosing defaults

`./piano bench --suite kite` uses Musyng Kite with the same MIDI and effects. It is absent by name from the published training list. Sample independence is unconfirmed. Kasper clean/room F1 99.56/97.46%, 20 misses, zero extras, 34/50 chords. Transkun 97.50/95.32%, 39 misses, nine extras, 21/50 chords. Both matched 74/74 repeats. Union F1 98.61% narrowly beat Kasper alone at 98.52%, recovering ten notes and adding nine. This reverses the primary-suite result by a small margin and gives insufficient reason to automate a merge.

### Open questions

Check quiet voices and octave additions on personally recorded acoustic material. Use corrected references from entire short excerpts and reserve other passages before tuning. Investigate stereo retention if phone channels differ substantially. [Sony hFT-Transformer](https://github.com/sony/hFT-Transformer) and [ByteDance piano_transcription](https://github.com/bytedance/piano_transcription) are potential additional baselines. Their public benchmarks do not establish an advantage on these recordings. Review weight terms before use. Prioritize listening before adding adapters or training.
