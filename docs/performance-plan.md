# Afterkey Mac performance plan

Use the [review](performance-review.md) for evidence and the [experiment log](../EXPERIMENTS.md) for results. Phase IDs are local to this plan.

| Phase | Outcome | Exit check |
|---|---|---|
| P0 · Baseline | Make the synthetic release benchmarks repeatable in isolated stores. | Record cache state, first MIDI, total time, peak RSS, Recent and enqueue timings. |
| P1 · Throughput | Batch queued Kasper work while keeping single drops immediate. | Compare end-to-end timings and exact notes/MIDI. Exercise mixed hits, failures, retries and restart. |
| P2 · Memory | Reduce long-import memory with recording-wide level matching. | Repeat 1, 5 and 10 minute tests. Verify canonical input, duration, loudness and peaks. |
| P3 · Responsiveness | Reduce queue scans and redundant Recent work. | Repeat 100–2,000 item tests. Verify order, deduplication, recovery and cross-client freshness. |
| P4 · Reuse | Measure repeated MIDI preparation and playback loads. Optimize where justified. | Count requests and bytes. Verify edited exports, result changes, cancellation and cleanup. |
| P5 · Integration | Rerun release benchmarks and regression suites. | Report before/after results, tradeoffs and remaining gaps, including live UI, energy and audio checks. |

One coordinator owns integration and updates phase status here. After P0, delegate independent work with disjoint file ownership. Coordinate shared queue edits and serialize performance runs. Preserve local-only operation and durable recordings, results and exports. Record evidence in `EXPERIMENTS.md` before closing each phase.

## Status · January 1, 2027

See [release measurements and limitations](../EXPERIMENTS.md#p5--final-release-comparison). The harness runs serially. P1–P3 used separate owners after P0 and shared the first integrated measurement pass. Timing comparisons are local spot checks.

| Phase | Decision and result |
|---|---|
| P0 complete | Run `./mac/performance` with port 28746 free. Use `--panel` for a visible synthetic SwiftUI run. Each invocation creates a temporary store. To repeat the original baseline, put the harness and both PerformanceTests files in a configured scratch checkout of `9465b53`. |
| P1 complete | Submit at most three waiting takes. Keep uploads over 2 MiB and resumed tickets separate. Split worker groups over 30 s of uncached audio. Preserve per-clip tickets, marker recovery, cache evidence, individual failure and retry. Three short drops finished 45% sooner. The first MIDI arrived 2.63 s later. A single drop has no batching timer. |
| P2 complete | Carry K-weighting state between blocks. Apply a single gated gain in a second pass. The input and listening WAVs matched P0 exactly, with 114 MiB peak import RSS at ten minutes. Preserve the renderer fingerprint. Rerun compatibility tests when upgrading pyloudnorm because the meter uses its private filter definitions. |
| P3 complete | Use ordered set membership and remove superseded failures in one pass. Refresh once per poll cycle with completions. Bound metadata caches to 4,096 entries each and recheck both files on disk to see other clients. Warm Recent was 7.35 ms at 2,000 items. Cold scans and collections larger than the caches still require parsing. |
| P4 complete | Reuse up to ten MIDI entries of at most 1 MiB each, checking collection identity and canonical bytes. Preserve Finder edits through the existing exporter. Revalidate renders with the service and stream directly from local files. This removes WAV downloads without another audio cache. |
| P5 complete | Verified signed release, standard-port conversion, isolated clean launch, live panel, offline playback, Python and Swift suites, model smoke and the four-condition baseline. All eight sets of stored metrics matched. One clean launch failed verification before three successful repeats. Device output latency, compositor timing and physical power remain unmeasured. |

## Follow-up priorities

1. Investigate incremental worker publication if the first MIDI matters more than total batch time. Measure both again before changing the cap.
2. Repeat cold launches with service startup diagnostics if collection verification fails again. Do not log private paths, recording names or raw predictions.
3. Profile actual device latency, compositor frames and energy with Instruments on synthetic audio. Check cold and above-cache-size libraries before considering a persistent Recent index.
