# Experiment log

## 2027-01-01 · Native release rehearsal

Ran `./mac/release 0.2.0` locally at `4d7ecc1` (build 60). The 16 release
checks, 31 Rust tests, 9 SDK tests, CLI smoke, two-AAC recovery test and
44 Mac tests passed in a logged-in session. The recovery fixture now waits
for the original scheduler to release its writer lease. The restricted
sandbox could not run automatic Core ML reliably.

The ad hoc app was 69.24 MiB, compressed image 48.18 MiB and corresponding
FFmpeg source ZIP 10.58 MiB. Both the relocated app and a copy from the
read-only image processed the bundled middle C offline in 4.08 s and
reopened in 0.05 s. MIDI, WAVs, reuse, signature and checksums passed.
Changing one sample in a disposable copy broke signature verification.
The package check rejected a mismatched build. An isolated rebuild from
the FFmpeg source kit produced the same unsigned executable hash.

Developer ID, notary responses, stapling, Gatekeeper and GitHub commands
were simulated. No submissions, tags, uploads or clean-Mac tests.

## 2027-01-01 · Recent list scrolling

Tested release revision `e49dd77` in an isolated copy on a 120 Hz display.
A click-through NSPanel hosted the SwiftUI panel with ten synthetic ready
rows. The probe supplied MIDI bytes locally, retained real export handling
and sent a three-pixel wheel event directly to the scroll view on each
display-link callback, reversing every 80 ticks. Two 2.8-second passes per
condition alternated steady scrolling with a stress case that refreshed the
same rows every 80 ticks. Median offset change was three points throughout.

| Variant | Callback count per pass | Longest gap per pass |
| --- | --- | --- |
| Original, steady | 336 / 333 | 16.5 / 22.3 ms |
| Original, refreshing | 318 / 316 | 36.6 / 32.0 ms |
| Retain MIDI handles, steady | 337 / 331 | 13.8 / 26.7 ms |
| Retain MIDI handles, refreshing | 319 / 319 | 40.8 / 36.0 ms |

Median callback spacing was 8.33 ms throughout. Keeping the handles visible
during revalidation did not reliably reduce stalls. Discarded that change.
These numbers measure main-thread callback spacing. Actual frame presentation,
trackpad momentum and the live popover still need profiling. The stress case
refreshes more often than a settled list does in normal use.

## 2027-01-01 · Afterkey rename

Built and verified the signed local release bundle. The native tests covered
the new service identity, workbench title, preferences and recovery markers.
The Python suite checked library selection and migration. Both workers
produced 40 notes on the six-second synthetic Salamander repeat. In the
browser, switching from original to Kasper to Transkun crossed the five-second
loop boundary with the playhead following the clock. A selection exported
with an `MThd` header. Inspected the workbench at 1440×900 and 1050×740.

Earlier entries use the current product name and command spelling for
readability. Those checks ran with the former Keyframe builds. The archived
patches retain their original contents.

## 2027-01-01 · Mac performance review

At `9465b53` on Apple Silicon, Swift 6.1.2 release build. Used isolated stores and the synthetic Fluid room AAC. These are local spot measurements. The Swift harness used the native queue and owned loopback API, with offline playback and no visible popover. Model misses used empty local result and probability caches. The system and JIT caches were left intact.

- **One drop.** The service took 655 ms to become ready. After startup, enqueue through queue finish for a six-second FFmpeg cut at 49 s took 4.37 s including 3.72 s worker wall time and 1.64 GB sampled peak worker RSS. The two confirmed cache hits took 9.7 and 8.2 ms. Preparing the 41-note MIDI took 9.7 ms initially and about 2 ms subsequently. Loading both WAVs and preparing the offline player took 77 ms initially and 9–10 ms subsequently.
- **Three drops.** Compared the underlying Kasper pipeline after import for six-second excerpts beginning at 5, 24 and 40 s. One call to `run(clips, ...)` took 6.26 s, then three separate calls in another fresh store took 11.34 s total. All were cache misses. Notes and MIDI bytes matched for each pair. Sampled worker peaks were 1.64 GB batched and up to 1.62 GB individually. One trial per mode, excluding Swift, HTTP and polling. Batch publication waits for the worker to finish all three.
- **Large drops.** Timed synchronous `JobQueue.enqueue` with prebuilt unique local URLs, cancelling the drain after timing and before import in a scratch copy. 100, 500, 1,000 and 2,000 files took 1.6, 35, 139 and 541 ms respectively on the main actor.
- **Recent.** Direct `lab.api.recents()` median of seven calls after warmup, with 10, 100, 500, 1,000 and 2,000 full-recording manifests plus one seed clip, no saved results, and input WAVs for the top ten. Times were 2.7, 8.6, 30.5, 62.6 and 133.5 ms respectively. Excludes HTTP, Swift and row preparation.
- **Long imports.** Repeated the six-second AAC using FFmpeg stream copy. Fresh Python processes calling `prepare` for roughly 1, 5 and 10 minutes peaked at 190, 514 and 917 MiB RSS respectively. Includes the interpreter and libraries. Excludes the FFmpeg child, model and Swift app.

## 2027-01-01 · Local Mac install

In a disposable home, `./mac/install` installed and updated the release bundle and refused an unrelated directory named Afterkey.app. Installed in `~/Applications` and verified the signature with `codesign --verify --strict`. The installed copy passed `swift mac/clean-launch.swift --installed` with a minimal PATH, matching scratch collection, silent AAC import and clean shutdown. The checkout still supplies the backend and models.

## 2027-01-01 · Afterkey Phase 5

[Build, everyday use and isolated checks](mac/Launch.md). Used disposable stores, generated AAC and offline audio rendering. No personal collection, login change or DAW session used.

- **Launch and diagnostics.** Both debug and optimized ad hoc bundles passed strict signature verification. LaunchServices with only system directories in PATH started the API, created a matching marker, accepted a silent two-second AAC and quit with the port free. No terminal-launched service or browser required. This approximates a fresh login. The existing desktop session remained open.
- **Ownership.** Concurrent discovery started one usable service. A second controller attached and quit without stopping the API or frontend. A foreign HTTP server recorded exactly GET /api/health and stayed alive. A different collection received no upload. Missing API Python failed with setup guidance. With web dependencies unavailable, delivery still returned the same MIDI. The first Vite CLI test left a listener alive. Stopped the test listener and added an explicit stdin watcher. Repeated service and release checks confirmed both ports closed. Identity probes protect against accidental conflicts. A malicious local listener or a port swap between requests remains outside this check.
- **Conversion and restart.** The native pasteboard reader and queue accepted the Phase 3 synthetic Study pair. Enqueued a renamed byte copy while the first take showed Processing, followed by corrupt AAC and another valid file. Only the corrupt item failed. Two recent rows, 41 and 20 notes. Save As with an injected destination matched the named exports (SHA-256 prefixes 528267647a8b and 702f644a3c85). Restarting the controller and dropping the renamed copy produced the same ID, first-poll completion, unchanged raw prediction modification time and identical bytes. Repeated the release test under a macOS process profile denying outbound IP except localhost. This checked reuse without disabling networking system-wide. The UI badge alone remains a first-poll inference.
- **Crash.** In a separate offline store seeded an interrupted ID for a six-second AAC at 40 s. Killed only the test app once the worker log appeared. Its API drained the 30-note job and released the port. Relaunch cleared the marker without changing result.json modification time. Unimported files need another drop.
- **Quit during work.** Held the scratch worker lock, requested termination, saw both buttons, selected Cancel Quit and requested termination again. The app remained alive with the marker present. Selected Finish and Quit, released the lock and verified MIDI publication, marker removal, exit status zero and port closure. Accessibility calls timed out as the dialog disappeared, so cancellation has weaker evidence than the final exit.
- **Workbench.** Opened the controller’s link in a named isolated browser. The 41-note take was selected among two same-name recordings. Ran Transkun noext there and saw 32 notes and the enabled MIDI control. Closed the test session. The default browser handoff itself was not automated.
- **Regression.** Normal Swift tests passed. With delivery and service fixtures, 23 tests passed including silent audition, switching, pause, dismissal, drag pasteboard and export. The opt-in releaseConversion test passed separately. Isolated smoke passed with 12 Python passes, one opt-in skip, the existing Starlette warning, seven Bun passes, Ruff, Biome, typecheck and build.

### Tracked source check

Exported `f38b3a1` with `git archive` into a temporary directory. Reused installed dependencies and sample banks with disposable stores. The archive included the backend and native integration without applying patches. `./smoke` passed (12 Python tests, one skip, one warning, seven Bun tests, lint, typecheck and web build). `swift test --package-path mac` reported 23 passes with the default environment. `./mac/build release` and strict signature verification passed. This check did not reinstall dependencies or rerun model inference.

### Phase 5 physical recheck

The operator reported the following results after the isolated 41-note Study run. Automated pointer drags showed a Study URL on the drag pasteboard but did not establish delivery even to the empty Finder control. The DAW results below come from manual testing. Imported note counts were not reported separately.

| Check | Operator result |
|---|---|
| Logic Pro | MIDI drag worked. |
| Bitwig Studio | MIDI drag worked. |
| Direct Voice Memos | Failed. Follow-up deferred by request. Drag to Finder first. The failure mechanism is unknown. |
| Drag during audition, VoiceOver and device change | Reported good. |
| Fresh login | Passed. The operator confirmed that launching Afterkey.app from Finder after login worked without first opening a terminal or browser. Conversion was tested separately in an isolated store. |

#### Original release checks

| Physical check | Evidence and limits |
|---|---|
| Finder | Prior closed-icon drop and outbound copy confirmed in Phases 2 and 3. Phase 5 used file URLs on a private pasteboard. No physical repeat, live drag during playback, device swap or VoiceOver session. |
| Logic Pro | Installed and closed. No disposable arrangement or safe cross-app drag available through app-scoped automation. Region import unverified. |
| Bitwig Studio | Stable and beta installed and closed. No disposable arrangement or safe cross-app drag. Region import unverified independently. |
| Direct Voice Memos | No isolated synthetic memo available. Kept the personal library closed. Temporary file URL accepted in tests, promise-only rejected. Drag to Finder first. |

## 2027-01-01 · Afterkey Phase 4

[Native reproduction and controls](mac/Audition.md). Built and verified the signed debug bundle. Used the isolated Phase 3 pair of same-name AAC excerpts with 20 and 41 Kasper notes. All 17 Swift tests passed with the fixture. Normal runs skip the two API tests. Isolated smoke passed with 12 Python passes, one opt-in skip, a Starlette deprecation warning, seven Bun passes, Ruff, Biome, typecheck and build.

- **Timing and routing.** AVAudioEngine manual rendering at 44,100 Hz in 256-frame blocks (5.805 ms). Opposite signs and distinct attack offsets on two mono streams. Across 128 periods of 4,096 frames and 127 gain switches, every selected attack was at its expected frame (maximum error 0, no drift). Checked the ramp through zero and selected polarity after 1,536 frames. Five non-block-aligned seeks hit the expected attack. The next 512 samples after pause and EOF were zero. Stop rejected render and replay.
- **Integrated path.** The fixture test used the verified API, exact recent result IDs, canceled load, shortcuts, pause used by drag, selection replacement, collapse and reopen. The playhead advanced by 4,096 frames after an offline pull. The paused graph returned 512 zeros. Only the expanded take retains notes and file handles. WAV downloads stream to temporary files unlinked after opening. Clip detail JSON still includes other results during decode.
- **Native inspection.** A temporary accessory build opened the popover and posted local key events. Only scratch WAVs were replaced with equal-length zeros for device output, then restored before the final fixture run. Inspected synthetic hosting-view captures with forced Aqua and Dark Aqua and a system window background. Down selected the 41-note take, Right sought one second, Space played, and 2 switched to MIDI. The clock moved from 1.552 to 2.245 s and the cursor advanced. Up stopped the old player and selected the 20-note take paused on Original. Escape while playing released the graph. After the close animation, reopening restored 0.363855 s paused. The termination callback stopped a playing graph. Held references reported inactive after row change, close and quit.
- **Memory.** Sampled process resident size via mach_task_basic_info, 53,408 KiB before expansion and 77,920 / 78,064 / 77,888 KiB after 10 / 20 / 30 alternating loads following captures. No sustained growth in this short run. Long takes, physical device changes, live VoiceOver and physical drag during playback remain unverified.

## 2027-01-01 · Afterkey Phase 3

[Reproduction](mac/README.md#phase-3-midi-delivery). Fresh temporary store and verified loopback API. Two synthetic six-second fluid-room AAC excerpts uploaded as Study.m4a. Compared each full job result with notes.mid, the API and the named copy. No playback. The test build opened the popover automatically and started Save As in a scratch folder because the closed status item was inaccessible to automation. Initial panel and drag checks used regular app mode. Rechecked Down and ⌘R in accessory mode. The checkout retains normal launch behavior.

| Start | Notes | Result prefix | Named export | Bytes | SHA-256 prefix |
|---|---:|---|---|---:|---|
| 49 s | 41 | f55255a45280 | Study - 8526e3b0.mid | 343 | 528267647a8b |
| 24 s | 20 | eba6e1d1fabe | Study - 1622e4e3.mid | 201 | 702f644a3c85 |

- ⌘S on the second row saved the 41-note bytes. Repeating showed Replace. Canceled both prompts and verified the existing bytes. Both named files retained their inodes across dismissal and relaunch.
- Moved the 41-note export and 20-note canonical MIDI aside in scratch. Reopening regenerated the first and withheld the second handle. Transcribe restored the second. Both matched the originals.
- **Finder passed.** Row menu revealed the selected 20-note file. Down then ⌘R revealed the 41-note file. User performed the physical 20-note drag into the disposable destination. Verified identical bytes and three distinct inodes for destination, export and canonical file.
- **Logic Pro unverified.** No safe automated cross-window drag into a disposable arrangement. Recheck in Phase 5.
- **Bitwig Studio unverified.** Same cross-window limitation. Recheck independently in Phase 5. Neither DAW was launched.
- Native tests include a unique pasteboard round trip with the live API fixture, external copy mask, cancellation, concurrent writers, edited and unsafe names, missing files and protection of canonical paths. The pasteboard test alone cannot verify a DAW import.

## 2027-01-01 · Afterkey Phase 2

[Build and reproduction commands](mac/README.md). Fresh temporary store, loopback API, matched health and collection marker. All inputs were generated from fluid-room.m4a. No listening or personal recordings. The first Finder drag onto the closed prototype printed `DROP ["Attack.m4a"] active false` and exited before popover work began.

The native picker check used a temporary copy that opened the popover at launch and after panel acceptance and set the starting folder to Batch. The shipped build leaves the popover closed on import. The real NSOpenPanel, queue, API and Kasper worker were used throughout. The initial popover showed Existing.m4a (six seconds, Transcribe) from a separate multipart upload. The accessibility tree showed 02 failing with “Unable to decode audio”, 03 Processing and 01 Queued · next. Retry repeated HTTP 422 for 02 without affecting completed rows. Reimporting 03 produced one “Already transcribed” row at the top, with three total recents including Existing. Both 03 jobs returned the same result ID. Clip detail matched both valid picker counts and IDs.

| Six-second AAC | Start in fixture | Kasper notes | Result ID prefix |
|---|---:|---:|---|
| 03.m4a | 40 s | 30 | `f4b5428dcbb6` |
| 01.m4a | 24 s | 20 | `eba6e1d1fabe` |
| Attack.m4a | 49 s | 41 | `f55255a45280` |

The user repeated the closed Finder drop on the final signed bundle and confirmed Finder focus and the activity-to-completion dots. Attack completed with matching job and recent result IDs and audio available. No synthetic Voice Memos item was available. A native pasteboard test accepted a temporary .m4a URL, filtered a text URL and rejected promise-only metadata. This does not establish which representation Voice Memos supplies. Use Finder first.

## 2027-01-01 · Afterkey Phase 1

In separate temporary stores, `./smoke --models` scored 40 notes and onset F1 1.0 for each default worker on the six-second Salamander repeat excerpt. The opt-in API test (`AFTERKEY_MODELS=1 ./smoke`) synthesized the repeat section directly, uploaded it as a recording and verified 40 notes per model, default checkpoints, distinct result IDs and playable file headers. See [synthetic responses](web/API.md#example-responses). Adapter caches were available. This checks integration only, with no cold-start or accuracy comparison.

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

### Afterkey phase 6 · Protect edits and exact result delivery across retries and failures

Reproduced truncated MIDI, stale flag saves and malformed manifests with synthetic inputs. Checked changed refresh and render failure against original MIDI and audio. Independent reviews prompted fixes for partial selection, drag identity and refresh retry. Smoke passed (16 Python, 13 Bun), 26 Swift tests passed. At 1440×900 and 950×730 inspected the synthetic roll. Loop 5s, 1/2/3 and X twice per model tracked the playhead across 4.744 → 0.423 s. Selection returned MThd. Physical drag and quit UI were not exercised.

### Afterkey phase 7 · Keep saved versions discoverable independently of current defaults

Checked legacy manifests with missing input, changed fingerprints and no inference cache. Both clients prefer the current default, then newest saved default, then newest override. Links pin exact model IDs. Review led to pinning selections before repair. The browser disabled a missing linked version and restored playback after rebuilding a deleted synthetic render. Smoke and Swift passed, including isolated owned and attached service tests after closing the development server.

### Afterkey phase 8 · Add a verified copy-only migration and shared library selection

Interrupted a mixed synthetic copy and resumed it. Verified byte preservation, distinct service identity, unchanged source, edits, pending state, repeat import, reruns with evicted caches and refusal of unexpected destination contents. Independent review prompted stronger inventory checks and legacy render handling. Smoke passed. An initial combined Swift run reported one issue without captured detail. The isolated rerun and combined library and service suite passed (30 tests). No personal migration, activation or installation.

### Afterkey phase 9 · Separate storage, workers, publication and experiment reporting

The public lab.core facade and HTTP jobs use one pipeline. Synthetic CLI and queue requests shared one inference, invalid output released reservations, and cached reruns preserved files and timestamps. Independent review reproduced distinct versions collapsing in a batch with identical PCM. A per-recording lookup fixed both batch orders. Smoke passed and the expanded Python suite passed 29 tests. An isolated default bench matched every curated baselines/v1 metric for both adapters on all four conditions.

### Afterkey phase 10 · Track submitted work and audition only the selected transcription

The two-AAC release fixture ran real Kasper, recovered interrupted work and preserved MIDI across restart. Isolated service, library, drag pasteboard and offline audition checks passed. Fixed a flaky foreign-listener test by consuming the complete port line. Simulated an output change. Physical device swaps and Finder, Logic and Bitwig drags remain manual. Smoke passed with 33 Python tests. Warm recents avoided reading unrelated notes in 100 versions. Metadata is still statted per version with up to 4096 summaries cached. Review led to a missing-version restart hint and clearing stale reuse badges.

### Afterkey phase 11 · Separate workbench workflows and preserve unaffected audio tracks

Smoke passed. Inspected 1440×900 and 950×730 synthetic views. Loop 5s tracked 4.321 → 0.171 seconds through 1/2/3 and X twice per model, with corresponding playhead movement and MThd selection export. Changing and rebuilding Kasper kept Transkun playing with just one new audio request. Electric and pluck switches worked. A conflicting save preserved both the draft and concurrent flag after retry. Independent review prompted earlier result pinning, control locking during saves and cancellation of scheduled gain changes.

### Afterkey phase 12 · Verify adapter assets and isolate inference, decoding and render caches

Both real workers ran against four isolated synthetic conditions. Every curated baselines/v1 metric matched and all eight note arrays were identical to Phase 9. A Kasper onset threshold of 0.3 on fluid-room.m4a regenerated notes with two member cache hits. The independent ensemble verifier confirmed 336 notes across 3901 frames. Review led to binding cache digests to keys, verifying extracted weights and keeping diagnostics usable with broken storage. Tests exercise damaged probabilities, invalid upstream state and saved history with missing adapter metadata. Model smoke passed (51 Python and 25 Bun), as did four adapter option tests, mac/doctor and 33 Swift tests including synthetic delivery and audition. No live library changes.

### Afterkey final review

A synthetic legacy version with missing MIDI caused Recents to generate the export twice. Bypassing the summary cache for missing files restored the original bytes once per deletion, including repeated deletions. Consolidated supported model names and removed an unused native queue initializer. Model smoke passed with 52 Python and 25 Bun tests. All 33 Swift checks passed with isolated service, library, audition and delivery fixtures.

### Afterkey · Mac panel, clipboard and rapid scrubbing

With an isolated collection and private pasteboard, a six-second synthetic
WAV from salamander.wav (10–16 s) passed through the native paste path,
local Kasper worker and offline audition loader. The result contained 19
notes. Inspected offscreen AppKit renders of the populated panel and
Settings in dark green and light violet. Native tests cover mixed paste
types, retry and staging cleanup, preferences, contrast, icon frames,
completion color, raster coordinates and drag throttling.

On a synthetic 10,000-note roll at 324 × 84 points and 2× scale, the median
of three optimized Core Graphics runs for 100 redraws was 579 ms building
and filling paths versus 2.66 ms compositing a cached image. Initial
rasterization took 0.75 ms. This isolates drawing cost. Live scrolling FPS
and physical trackpad response remain unmeasured. A one-second simulation
of 240 drag events issued 12 preview seeks plus the final position.

Swift tests, release signing and ./smoke passed. The local workbench check
used salamander.wav (43–51 s), both workers and a five-second loop.
The clock and cursor wrapped together during source switches and the
selection download began with MThd. At 1440 × 900 the workbench fit.
At 830 × 790 the existing right sidebar extended beyond the viewport.
No web code or personal library data changed.

### Afterkey · Light mode backdrop

The original offscreen preview added a window background that masked the
transparent Light panel. Replaced the clear fill with opaque off-white.
A new offscreen test samples Light over black and Dark over white.
All 43 Swift checks passed. Verified the installed release signature and relaunch.

### Afterkey · Menu bar edge clicks

Sent synthetic AppKit mouse events directly to a temporary status window.
The button ended 7.5 points below the top edge. At offsets of 0, 0.5, 1
and 10 points from the top, the previous overlay triggered 0, 0, 0 and 1
actions respectively. Forwarding clicks to the native button on mouse-down
triggered one action at every offset. All 44 Swift checks passed, including
overlay event forwarding, file URL registration and the panel click path.

### Afterkey · Popover footer

Verified the compact footer and bottom fade in a native window with ten
synthetic rows in Light and Dark. Scrolling to the last row leaves its
trailing divider below the viewport, so the fade ignores that spacing.
The list gained 15 points of height without resizing the popover.

## 2027-01-01 · Native optimization P0–P5

P0 at 9465b53. Run `./mac/performance` from the checkout with loopback 28746 free. Each invocation prints a new temporary directory. Leave system and JIT caches warm, start with empty collection and probability caches. First MIDI includes upload, polling, Recent, up to one 5 ms observation interval and named export preparation. Total includes this preparation and queue drain. Single trials, synthetic only.

- Six seconds at 49 s took 4.151 s, then 26 and 20 ms with confirmed reuse. Three at 5/24/40 s took 4.143 s to first MIDI and 12.337 s total. Four worker profiles, peak 1,654 MB.
- Main actor enqueue at 100/500/1000/2000 took 1.50/33.54/132.86/533.53 ms. Direct warm Recent median of seven with one additional seed took 6.93/27.41/54.18/110.24 ms.
- Fresh Python process peak RSS at 60.140/300.698/601.397 seconds was 189.7/515.7/920.5 MiB. Retained temporary reference WAVs for exact comparison.
- Three additional prepares of the same export took 4.0/3.2/2.4 ms. Offline playback opens took 71.5/10.1/10.1 ms with six WAV GETs.

### P1–P3 · First integrated pass

- P1 single 4.121 s, hits 19.8/14.6 ms. Batch first MIDI and total 6.806 s (45% shorter total, first 2.66 s later), sampled peak 1,694 MB. Compared all four note arrays (41/19/20/30) and canonical MIDI bytes with P0, all identical. Limit batches to three and 30 s of aggregate uncached material. Preserve individual jobs and the existing submission route.
- P2 fresh-process RSS 111.5/112.4/113.8 MiB. Compared all six WAVs against P0 byte for byte, including headers. Identical frames, loudness, peaks and dynamics. Streaming uses a second disk pass and keeps per-hop energies. The renderer fingerprint remains unchanged.
- P3 enqueue 0.158/0.612/1.248/2.528 ms. Warm Recent 2.24/3.30/4.58/7.91 ms. Retain linear file checks with bounded parsing caches to detect other writers. No persistent index.
- P4 baseline on the 601.397 s import with a synthetic one-note manifest and same-duration WAV copied as a render to isolate transfer. Three offline opens took 292/238/230 ms and downloaded six WAVs totaling 318,259,464 bytes. No physical output.

### P4 · Playback and delivery

Initial long playback rerun took 58/5.8/4.5 ms. The native client asks for an exact validated result and the API returns a storage class. AVFoundation opens the pair read-only in place. No second audio cache or new temporary file lifecycle. An older API still uses the existing streamed download fallback. A bounded MIDI cache checks collection identity and compares canonical bytes, then uses the original collision-safe exporter. Independent review prompted the identity check and a fallback when the system cache is unavailable.

### P5 · Final release comparison

Run `./mac/performance --panel` for the visible test as well. Run one benchmark at a time. The queue test uses a dedicated verified API with startup excluded. Import RSS excludes FFmpeg, Swift and inference. Worker peaks use decimal MB, import memory uses MiB. These are paired spot checks on this Mac. Polling granularity is 400 ms, so small transcription time differences carry little weight.

| Synthetic task | P0 | Final |
|---|---:|---:|
| Single drop through prepared MIDI | 4.151 s | 4.163 s |
| Two repeat drops | 26 / 20 ms | 18 / 17 ms |
| Three drops, first prepared MIDI | 4.143 s | 6.776 s |
| Three drops, complete | 12.337 s | 6.776 s |
| Max sampled worker RSS | 1,654 MB | 1,687 MB |
| Import RSS, 1 / 5 / 10 min | 190 / 516 / 921 MiB | 110 / 114 / 114 MiB |
| Enqueue 100 / 500 / 1,000 / 2,000 | 1.50 / 33.54 / 132.86 / 533.53 ms | 0.16 / 0.63 / 1.27 / 2.52 ms |
| Warm Recent, same counts | 6.93 / 27.41 / 54.18 / 110.24 ms | 2.36 / 3.37 / 4.66 / 7.35 ms |
| Three repeat MIDI prepares | 3.97 / 3.16 / 2.43 ms | 0.39 / 0.33 / 0.23 ms |
| Three short playback opens | 71.5 / 10.1 / 10.1 ms | 66.3 / 5.4 / 4.5 ms |
| Three long playback opens | 292 / 238 / 230 ms | 56.6 / 5.8 / 4.5 ms |

Compared the four native note arrays and MIDI files directly and all three input/listening pairs against P0. Every comparison was exact. Same API log scope before the panel test, seven MIDI GETs became two (1,893 → 559 payload bytes), six short WAV GETs became zero (3,182,856 bytes avoided). Three long opens also needed zero WAV GETs. The long test isolates I/O and uses a minimal note list. The separate two-AAC integration check used real model renders.

**Live panel and idle.** Four synthetic rows, visible nonactivating NSPanel hosting the real SwiftUI panel, 132,300 offline frames paced over three seconds, two switches. Recorded 84 playhead changes with median/p95/max intervals 35.5/37.5/38.4 ms. Final paused position was 3.000 seconds. Swift test process used 0.03% of one core paused and 28.8% during the instrumented run including manual rendering and SwiftUI observation. These are update intervals, not compositor frames. A separate LaunchServices release process with the panel closed, two seconds settling then six seconds of psutil sampling, showed 0.0% CPU rounded and 30.0 MiB RSS for Afterkey, 0.3% and 124.0 MiB for its API. No power meter, physical audio latency, device switch or DAW tests in this pass.

**Regression.** `AFTERKEY_MODELS=1 ./smoke --models` in a fresh store passed 75 Python and 25 Bun tests, Ruff, Biome, type checking and web build. One Starlette deprecation warning. Both workers returned 40 notes and onset F1 1.0 on the six-second repeats. The checkout passed the optimized release conversion, restart and workbench handoff, then the Swift suite with delivery, service and library fixtures (49 discovered, four opt-in checks skipped there and exercised separately). Verified the ad hoc bundle with strict codesign. The initial Vite test conflicted with an existing checkout server. A temporary checkout isolated that test but differed in library path resolution. After the owner quit Afterkey the original checkout passed on standard ports. The first clean launch failed collection verification. A repeat and a separate instrumented idle launch passed with minimal PATH and synthetic AAC. No installed bundle was replaced.

**Accuracy and launch follow-up.** A separate fresh-store `./piano bench --label native-final` ran all four primary conditions with both models, all eight cache flags false. `./piano compare baselines/v1 RUN` returned zero deltas. Direct comparison of every stored baseline metric also matched for every condition. Kasper scored 99.01% pooled onset F1, 26 misses (14 quiet inner), one extra and 77/100 exact chords. Transkun scored 96.88%, 68 misses (40 quiet inner), 16 extras and 56/100 exact chords. Both retained 148/148 repeats. This is synthetic regression evidence only. A final uninstrumented clean launch passed, giving three consecutive passes after the initial unexplained failure. `./mac/doctor` passed against the isolated store. No test listeners remained.

**Tradeoffs.** The size check excludes uploads over 2 MiB from grouping before decode. Smaller compressed files can still delay a neighbor during import. An uncached worker batch publishes after inference returns, so the first drop in a group waits for other members. Reducing this delay without giving up throughput would require earlier publication from the worker. Recent still performs linear metadata checks. The streaming import uses pyloudnorm filter definitions through a private attribute. Keep byte-equivalence tests in the dependency upgrade process.

## Private Mac beta 0.1.0 · January 1, 2027

Apple Silicon, macOS 15.8.3. All conversion inputs were synthetic. The
standalone app contained 647.1 MiB of files (675 MiB allocated locally).
The pinned ensemble was 65,049,259 bytes compressed and 62.2 MiB extracted.

- With preinstalled weights and fresh caches, importing the bundled
  Salamander middle C MP3 through the relocated API took 20.01 s to reach
  a rendered result. A second cold run with the checkout and external
  network denied to the service and worker took 19.25 s. Both WAVs had
  signal and the five-second MIDI parsed with a nonzero note-on.
- Stopping a download after its first block and restarting setup in the
  same temporary home took 20.96 s from retry through archive and tree
  verification, synthetic inference and activation. The following import
  took 8.34 s with compilation caches warm. These observations include
  download or startup costs as indicated and are not accuracy estimates.
- The native button advanced through download and preparation to the
  three usage instructions. Get Started opened Recent. An existing
  checkout service on 18746 refused attachment as intended. The final
  beta uses 18747 to avoid this conflict. LaunchServices with a minimal
  PATH, disposable weights, silent AAC import and idle quit passed before
  the port change.
- The six-second synthetic repeat passage produced 40 notes per developer
  model. During Loop 5s, 1 / 2 / 3 and X switched tracks, and 4.480 s
  wrapped to 0.194 s with the playhead moving back. The selection started
  with MThd. Checked 1440×900 and 900×750. The packaged workbench showed
  only Original and Kasper and played the Kasper render.
- Local release checks included actionlint, seven version cases and a
  stubbed GitHub CLI covering successful creation, an existing release,
  repository visibility, moved tag and bad checksum. No release was
  published. A hosted workflow run, physical clean-Mac Finder and
  Gatekeeper checks, and verification of downloaded release assets remain
  pending. See [the beta guide](mac/Beta.md).
- Final mounted 221 MiB DMG, build 1. Setup recovered from interruption
  in 22.05 s. Offline import to render took 6.95 s with checkout access
  denied. The copied app passed playback file, selection MIDI, relaunch,
  strict signature and SHA-256 checks. The opt-in two-worker Python suite
  passed 83 tests with one Starlette deprecation warning. The default
  Swift suite, 25 Bun tests, Ruff, Biome, typecheck and build passed.

## AfterkeyKit playback and MIDI parity · January 1, 2027

Generated one 12-second sweep across all 88 piano keys in ascending order
from MIDI 21, 110 ms spacing, 540 ms holds and velocity 80. Native SMF
output matched `lab.audio.midi` byte-for-byte. Correlation with
`lab.audio.synth` was 0.999972. Both mono 44.1 kHz renders measured
−24.00 LUFS with the lab meter. AVFoundation could inspect MP3 headers
but failed to decode under the restricted shell. Both playback and import
now use offline FFmpeg for decoding. Run
`./afterkey test --filter MediaTests` for deterministic overlap, reattack,
silence, level matching and selection checks using generated audio.

## AfterkeyKit · complete ensemble · January 1, 2027

M4 Pro, macOS 15.8.3, upstream v0.7.0 EMA step 150000. Exported s137 with
the same FP16 recipe as s42. Native seven-head verification against the
exporter's JAX signals passed (s137 max error 0.0071 loud stereo, 0.0005
silence). [Reproduce](adapters/kasper/README.md#complete-ensemble-comparison)
with Core ML Tools 9.0 and the full synthetic suite. Compared native
`ALL` to CPU FP32 JAX, each using 5 s windows, 0.5 s overlap, both
members stitched separately, FP32 probability mean and unchanged Rust
acoustic settings. No change to the research baseline.

All 2,013 predicted attacks matched one-to-one within 0.48 ms. No
difference in the following counts or offset F1 against the fixture score.
Each condition recovered all 37 repeated attacks.

| Condition | Missed | Extra | Quiet misses (velocity ≤40) | Exact chords | Offset F1 |
|---|---:|---:|---:|---:|---:|
| Fluid | 5 | 0 | 3/10 | 21/25 | .984 |
| Fluid room | 8 | 0 | 5/10 | 19/25 | .897 |
| Kite | 3 | 0 | 2/10 | 22/25 | .981 |
| Kite room | 17 | 0 | 5/10 | 12/25 | .849 |
| Salamander | 5 | 0 | 2/10 | 20/25 | .805 |
| Salamander room | 8 | 1 | 3/10 | 17/25 | .854 |

25 velocities changed by one. Three releases moved ≥10 ms. Kite room
G5 ended at 55.88 instead of 55.84 s with no intervening attack.
Salamander room B♭3 gained 20 ms at 40.30 s. Salamander E♭4 lost
20 ms at 50.74 s, clearing B♭5 by 5 ms instead of overlapping it by
15 ms. A/B excerpts retained locally. Synthetic timbres overlap training
families and cannot establish performance on unfamiliar pianos.

### Transcription speed on M4 Pro

**Core ML processed the full ensemble about 3× faster** by the ratio of
median processing times across the same six 78 s synthetic takes. Both
paths retained s42 and s137 and matched all 2,013 attacks.

| Python benchmark | Range per take | Median | Audio seconds per wall second |
|---|---:|---:|---:|
| CPU JAX worker | 10.63–13.21 s | 10.81 s | 7.2 |
| Automatic Core ML comparison | 3.43–3.78 s | 3.51 s | 22.2 |

The `kit-reference` runs used the per-take `seconds` fields in
`kasper.json` and `coreml.json`. The timers differ slightly. JAX includes
averaging and decoding. Core ML includes loading JAX reference arrays
and stops before averaging and decoding. Loading both Core ML packages
took another 3.81 s once. Neither timer covers app startup or rendering.
Device assignment and cold compilation were unmeasured.

In a separate five-take Swift CLI batch with shared models, successive
rendered results arrived **5.85–6.09 s apart** for 78 s takes (four
intervals between result creation timestamps, rounded to 10 ms).
This measures queue throughput after the first result. For the bundled
five-second middle C sample, the previous packaged Python path took
8.34 s with warm compilation caches and the rebuilt native image took
4.22 s after prior local tests. Startup and cache conditions differed,
so these runs give only a rough comparison of time to playable output.

On Fluid room the Swift engine exactly matched all 335 Python
Core ML events including velocities and unrounded times under each
corresponding compute plan. Comparing accelerated to CPU-only, maximum
changes were 0.126 ms onset, 0.234 ms release and one velocity step on six
notes. The CPU-only Swift test took 136.25 s wall under concurrent load.
Use automatic compute for native development when available.

The final comparison script also checked the six-second Salamander
repeat smoke clip. It matched all 40 attacks (37 repeats), with no
framewise disagreement at the 0.4 onset cutoff and one velocity step
changed. Personal evaluation and listening cues stay under `.lab`.

## Local native app and DMG · January 1, 2027

`./mac/package` and `./mac/dmg` produced a local ad hoc signed 0.2.0
build 1, 69 MiB app and 48 MiB image on disk. A fresh temporary library
with checkout access and outbound connections denied imported the bundled
Salamander middle C MP3, transcribed both members and rendered playable
PCM. A second process reused the same result. The mounted-image copy
passed strict signature and checksum checks, the 16 kHz FFmpeg float
pipe check for long takes, matching frame counts, non-silent playback
files and MIDI middle C. The two smoke invocations took 4.58 s and 0.05 s
after prior local tests. The first relocated build previously took 17.20 s.
No cache reset or device attribution. This was the headless smoke entry
point. Developer ID signing, notarization, clean-machine Gatekeeper and
redistribution clearance remain open. No release was published.

## Native development model preparation · January 1, 2027

`./afterkey build-engine --compile-models` took 1.00 s to prepare both
exports with the Rust build already current, then 0.14 s on an unchanged
run. Using disposable copies, a manifest whitespace change caused a fresh
compile. An invalid second manifest left the previous ensemble active.

I ran the same debug Swift CLI executable with automatic compute and fresh
libraries on six-second Kite WAV clips. Times cover process launch through
exit including import, inference and rendering. They exclude Swift build.
The compiled path ran second on the first and third pairs, first on the
middle pair. No system caches were cleared.

| Start (s) | Packages (s) | Precompiled (s) | Notes |
|---|---:|---:|---:|
| 5.33 | 4.843 | 4.305 | 19 |
| 14.15 | 4.618 | 1.560 | 19 |
| 28.35 | 4.604 | 1.509 | 35 |

Pitch, onset, release and velocity matched exactly on every pair. The
first precompiled run still incurred substantial startup time.

## Native integration recheck · January 1, 2027

- The Swift CLI reproduced the automatic Python Core ML harness exactly on
  all six complete synthetic conditions, including 2,013 unrounded notes
  and six byte-identical MIDI files. Fluid room ran on its own. The other
  five ran through the shared-model batch path.
- `./afterkey smoke` continued past an invalid WAV. A second process
  cancelled a refresh, interrupted a retry and resumed the job by its
  original ticket. Export of the earlier version stayed valid. The fast
  Swift suite and 31 Rust tests passed. The 381-second synthetic FFmpeg
  fallback matched all 85 half-precision model inputs with both FFmpeg builds.
- The [two-recording test](mac/README.md#reproduce-with-two-same-name-recordings)
  passed with 41 and 20 notes. A live click-through panel tracked offline
  playback for three seconds and 84 updates. The status button opened and
  focused the popover twice. The drag pasteboard delivered the selected
  bytes. Physical DAW drag and live speaker output remain unverified.
- The separate synthetic web check covered 1440×900 and 900×750.
  Original at 4.775 s switched to Kasper at 0.091 s and Transkun at
  0.422 s while the playhead wrapped from 524 to 59 then 92 px. X
  alternated both MIDI tracks with Original. Selection produced MThd.
- The final rebuilt image passed offline import and reuse in 4.22 and
  0.05 seconds on the same development Mac. No notarization submission.

## Native consolidation · January 1, 2027

M4 Pro, temporary native libraries, synthetic inputs only. The baseline
was `2962189`. These are local elapsed times. The OS file cache was left
alone. Use the same build mode and sample size for each comparison.

| Debug operation | Before | After | Initial cost after |
|---|---:|---:|---:|
| Submit, 100 historical jobs | 3.10 ms | 0.41 ms | 3.41 ms |
| Submit, 1,000 historical jobs | 25.75 ms | 0.59 ms | 29.59 ms |
| Submit, 5,000 historical jobs | 129.73 ms | 0.67 ms | 139.87 ms |
| Mac Recent, 100 recordings | 2.46 ms | 0.70 ms | 6.77 ms |
| Mac Recent, 2,000 recordings | 52.14 ms | 0.68 ms | 62.22 ms |
| History, 50 versions of 2,000 notes | 88.52 ms | 1.80 ms | 123.38 ms |

- `AFTERKEY_SCALE=1 ./afterkey test --filter historicalJobs` times submission
  through durable ticket creation, excluding work on a metadata-only clip.
  One initial call then the upper median of ten more per scheduler.
  A new process still discovers outstanding work by reading job snapshots.
- `AFTERKEY_LONG_PERF="$(mktemp -d)" swift test --package-path mac --filter recentPerformance`
  takes the median of seven calls including a cold rebuild. Synthetic rows
  contain metadata and empty history directories. Imports maintain ten IDs.
- `AFTERKEY_SCALE=1 ./afterkey test --filter LibraryScalingTests` measures a
  legacy library with no indexes, then the median of five repeat reads.
  The old history request decoded all notes. The new one creates small
  summaries on first read and checks source modification dates thereafter.
- Warm CLI help took 811 ms through SwiftPM and 6–9 ms with
  `./afterkey --skip-build --help`. Rebuild after edits.

`./mac/performance` in release mode with automatic compute delivered MIDI
for a six-second AAC in 1.49 s and reused it in 23 and 8 ms. Three other
six-second takes took 1.47 s to first MIDI and 3.34 s total. The 10-minute
import took 0.40 s. Recent at 2,000 rows took 43.73 ms to rebuild and
0.48 ms median. The relocated local bundle ran offline in 4.54 s on first
launch and 0.06 s on reuse.

The Swift tests exercised a missing sample bank, damage to same-length PCM,
an interrupted pinned repair, stale jobs after publication, and retry with
a newer version present. CPU CLI smoke also cancelled and interrupted work
from another process. The two-AAC Mac check produced 41 and 20 notes and
passed offline playback and pasteboard delivery. Full Mac tests need
system audio services. The restricted sandbox denied audio node creation
and nested sandboxing, so the suite and offline bundle test ran with those
system capabilities available. Physical DAW drag and speaker output remain
manual checks.

`./smoke` passed with an isolated Python store, including 76 Python tests
(one opt-in skip), Ruff, web checks and SDK tests. The real research workers
each scored 40 notes and onset F1 1.0 on the six-second Salamander repeats.
All 31 Rust tests passed.

**Full ensemble parity.** Built the debug CLI from `2962189` in a temporary
directory and compared it with `2c9a626` using the same compiled models,
Rust bridge, FFmpeg, samples and automatic compute. Ran one six-take batch
per build in separate fresh libraries, baseline first. Order was Fluid,
Salamander and Kite, each WAV followed by room AAC. Across all 2,013 notes,
pitch, unrounded onset and release, and velocity matched exactly. All six
MIDI files and both listening WAVs per recording were byte-identical.
Time from invocation to the last terminal event was 36.26 s before and
36.23 s after. This single paired run supports unchanged throughput.

## FFmpeg 7.1.6 maintenance

January 1, 2027 · Apple Silicon · local only

**Provenance and security.** [Upstream](https://ffmpeg.org/download.html#release_7.1)
lists Péter 7.1.6 (December 1, 2026) as the latest stable 7.1 patch.
Verified the XZ archive’s detached OpenPGP signature with OpenPGP.js 6.4.0
and checked the full key fingerprint against the download page. See
[the pin and rebuild procedure](mac/ffmpeg.md). The six distinct CVEs on
[the security page](https://ffmpeg.org/security.html) for 7.1.2 concern the
AAC encoder, JPEG 2000 and EXR decoders and DASH demuxer, all disabled here.
The signed Changelog through 7.1.6 also describes fixes in enabled paths,
including AAC USAC use-after-free, MOV sample index bounds, FLAC metadata
overflow and Ogg Vorbis header handling. Recheck upstream before shipping.

The configure flags and generated config_components.h match 7.1.1.
Only file and pipe protocols are enabled. Compiler dependency review found
803 inputs versus 804 previously, with no additions. The 20 component
notices match byte for byte. The upstream LGPL text lost form feeds only.

**Musical regression.** Verified the existing local app signature and saved
its bundled 7.1.1 executable (SHA-256
`eb65974ed6c739f0bc59c84c9296ed09121940f2bf695ff0a8ebbc7fef30fd37`).
Ran the same debug CLI twice via `./afterkey --skip-build --library "$D" run`
with fresh temporary libraries and explicit `AFTERKEY_FFMPEG`, old first.
Matched hashes of CLI, Rust bridge, s42 and s137 weights and all source
files. Both used `kasper-0.7.0-ensemble-auto-v1` and the default acoustic
decoder. All jobs completed without reuse. Discarded an earlier sandbox
attempt that denied automatic Core ML access.

| Complete synthetic input | Notes in each run |
|---|---:|
| Fluid clean / room M4A | 338 / 335 |
| Kite clean / room M4A | 340 / 326 |
| Salamander clean / room M4A | 338 / 336 |
| Kite WAV looped to 381 s | 1,656 |
| Salamander 42–52 s, stereo 48 kHz AAC / AIFF / FLAC / MP3 | 62 / 60 / 60 / 60 |

All 3,911 notes (2,013 in the six-condition suite) matched in order,
pitch, unrounded onset and release and velocity. All 11 MIDI files and
22 original and piano listening WAVs matched byte for byte. Each inference
WAV differed only at byte offset 67 in the ISFT tag (`Lavf61.7.100` to
`Lavf61.7.103`). Decoded PCM and frame counts were identical. The long
case failed as expected without a fallback executable in a separate Rust
bridge probe. The 16 kHz float pipe matched exactly, as did all 85 binary16
input windows for each member. No musical differences to review.

The sixth completion took 35.429 vs 35.802 s and the last took 58.794 vs
59.156 s from command start, including import, inference and rendering.
One paired run cannot establish a speed change. Median conversion alone
across all eleven files was 163.3 vs 161.9 ms over ten alternating pairs
including process launch and WAV writes, without flushing caches.

**Local release.** Doctor and `./mac/release 0.2.0` passed on `6af4b34`
(build 63). Passed 17 release tests, 31 Rust tests, 9 SDK tests, CLI smoke,
the synthetic conversion check and 44 Mac tests. The SDK and CLI smoke also
passed with the signed 7.1.6 tool explicitly selected. Relocated app and mounted
image passed isolated offline first use / reuse in 4.09 / 0.05 s and
4.04 / 0.05 s respectively. Verified SHA256SUMS.txt again after packaging.

| Artifact | SHA-256 |
|---|---|
| Afterkey-0.2.0-local-63-arm64.dmg | `2966d6f7ad74d8fe12b4702d76706ef3918bcba0ee5a62dd7ff1719bdc9c9eaa` |
| FFmpeg-7.1.6-source.zip | `72e1ef4b144b198a1affdfb340ab05b1e0203823a2a9d8480a26332b97019170` |

Extracted the ZIP outside the checkout. Compared the tarball to the
signature-verified download and the notices and script to the app. With
checkout reads and outbound connections denied, the documented offline build
reproduced version.txt and both pre-packaging binaries byte for byte.
Applying the same ad hoc signing identifier reproduced the bundled executable
exactly. Distribution clearance, Developer ID, notarization and clean-Mac
Gatekeeper testing remain separate release gates.
