# Keyframe Mac performance review

January 1, 2027 · Apple Silicon · Swift 6.1.2 release build · revision `9465b53`

[Phased plan](performance-plan.md) · [Measurements and test setup](../EXPERIMENTS.md#2027-01-01--mac-performance-review)

**Start with transcription throughput.** In a three-recording test, one Kasper batch finished 45% sooner than three separate calls and produced identical notes and MIDI bytes. Long-recording import memory is the next priority. Cached transcription and MIDI delivery were already fast.

## One recording

The native queue used a fresh, isolated local service and a six-second excerpt from the synthetic Fluid room AAC. The first transcription started after service readiness. The result and probability caches were empty, while system and JIT caches remained intact.

| Operation | Observed time |
|---|---:|
| Service startup to readiness | 655 ms |
| First drop through queue completion | 4.37 s |
| Worker time within that first drop | 3.72 s |
| Two confirmed repeat drops | 8–10 ms |
| First playback preparation | 77 ms |
| Subsequent playback preparation | 9–10 ms |
| First MIDI preparation | 9.7 ms |
| Subsequent MIDI preparation | About 2 ms |

Playback preparation includes loading both WAVs and preparing an offline player. It excludes the time until sound reaches a physical output device.

## Findings in priority order

### 1. High · Batch queued recordings

The [Mac queue](../mac/Sources/Keyframe/Queue.swift#L191) waits for each item to finish before importing the next. The [API job runner](../lab/jobs.py#L100) passes a single clip to the [pipeline](../lab/pipeline.py#L49), which already accepts multiple clips. Each uncached call starts a worker process.

| Three six-second excerpts | Elapsed after import | Peak sampled worker RSS |
|---|---:|---:|
| Three sequential calls | 11.34 s | 1.62 GB |
| One batch | 6.26 s | 1.64 GB |

All six requests missed the cache. Notes and MIDI bytes matched for each pair. This was one trial per mode in separate stores, excluding Swift, HTTP and polling. The observed 5.08-second saving applies to the pipeline. End-to-end savings still need measurement.

Use bounded batches for recordings already waiting. Preserve immediate single-drop processing and per-item recovery. The current batch waits for all inference before publishing results, so measure time to first usable MIDI alongside total completion time.

### 2. High · Reduce peak memory during long imports

[Recording preparation](../lab/recordings.py#L71) reads the entire decoded recording into memory. [Level matching](../lab/audio.py#L129) creates additional full-length arrays.

| Approximate recording length | Peak Python process RSS |
|---|---:|
| 1 minute | 190 MiB |
| 5 minutes | 514 MiB |
| 10 minutes | 917 MiB |

Each measurement used a fresh Python process and a repeated synthetic AAC. RSS includes the interpreter and libraries and excludes FFmpeg, the model worker and the Swift app.

Evaluate block-based processing with a recording-wide loudness and peak calculation. Applying independent gain to each block would change dynamics. Verify duration, level, clipping, block boundaries and the canonical model input.

### 3. Medium · Scale Recent refreshes and large drops

| Library manifests or dropped URLs | Recent handler | Main-thread enqueue |
|---:|---:|---:|
| 100 | 8.6 ms | 1.6 ms |
| 500 | 30.5 ms | 35 ms |
| 1,000 | 62.6 ms | 139 ms |
| 2,000 | 133.5 ms | 541 ms |

The columns represent independent tests. Recent timings are warm medians of seven direct Python calls with synthetic manifests and no saved results. Enqueue timings cover synchronous Swift work with prebuilt unique URLs, before any import.

- **Recent.** [The endpoint](../lab/api.py#L87) scans the collection to return ten rows. The queue [awaits a refresh after each item](../mac/Sources/Keyframe/Queue.swift#L208). Coalesce redundant refreshes and evaluate a rebuildable index that stays correct across CLI, web and Mac writes.
- **Large drops.** [Enqueue](../mac/Sources/Keyframe/Queue.swift#L150) repeatedly scans the growing list for duplicates and stale failures. Use a set for membership and remove superseded failures in one pass. Preserve drop order and retry behavior.

### 4. Medium · Reuse prepared MIDI exports

[Ready rows](../mac/Sources/Keyframe/Panel.swift#L280) restart MIDI preparation whenever the Recent revision changes. Measure request counts on unchanged refreshes. Reuse preparations by clip and result identity while handling deleted files and protecting user-edited exports.

### 5. Low · Avoid redundant playback downloads

[Reopening the popover](../mac/Sources/Keyframe/App.swift#L208) can restore an expanded take. [Audition](../mac/Sources/Keyframe/Audition.swift#L43) downloads both WAVs again. Measure repeated opens on long takes before adding a bounded cache for the last take. Preserve prompt playback shutdown, cancellation and result invalidation.

## What already works well

- AVFoundation streams both tracks. The playback clock stops updating when paused.
- The piano roll renders off the main actor and reuses a rasterized image.
- File uploads use bounded-memory copying.
- Confirmed cache hits and MIDI preparation are fast on the short fixture.

## Limits

These are local spot measurements and code-review findings. The Swift harness ran without a visible popover. Live SwiftUI frame pacing, idle energy use and physical audio output remain unprofiled. The proposed export and playback caching benefits are unmeasured. This review changed no production code.
