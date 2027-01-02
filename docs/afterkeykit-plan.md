# AfterkeyKit migration history

[Design](afterkeykit-design.md) · [Repo instructions](../AGENTS.md) · [Experiment log](../EXPERIMENTS.md)

**Phases 1–3 complete. Phase 4 needs a live DAW check. Phase 5 has a local DMG.** The CLI and headless tests came first. The menu bar is the first release target for musicians.

| Phase | Outcome |
|---|---|
| 1 · Compare the ensemble | Pick up the M4 experiment. Compare the full Core ML and JAX ensembles on complete takes. Bring noticeable musical changes to Sam for A/B review. |
| 2 · Build the CLI | Take a fixture through AfterkeyKit to MIDI. Agents can inspect notes, progress and errors from the shell in isolated libraries. |
| 3 · Test without the UI | Agents can reproduce queue failures, retry jobs and check which result gets exported through the CLI and Swift tests. |
| 4 · Connect the menu bar | Call the kit directly with a fresh library and no server. Use the desktop for playback, panel focus and dragging MIDI into a DAW. |
| 5 · Ship the Mac app | Reuse the DMG work for a signed, notarized build. Cover first launch and offline use. Resolve redistribution permissions before sharing. |

Later, serve the React workbench through an on-demand Swift HTTP adapter. The CLI can remain internal.

## Coordinator handoff · January 1, 2027

**Musical comparison accepted. Physical DAW drop still unverified.** No release, upload or installation. The obsolete Python tag workflow has since been removed.

| Phase | Status and evidence |
|---|---|
| 1 | Sam accepted the isolated merged bass attack after listening. Automatic Core ML matched all 2,013 JAX attacks across six synthetic conditions. Swift notes and MIDI matched the Python Core ML harness exactly. [Core ML processing was about 3× faster on M4 Pro](../EXPERIMENTS.md#transcription-speed-on-m4-pro). Use `AFTERKEY_COMPUTE=cpu` in restricted environments. Keep decoder settings fixed. |
| 2 | [CLI and kit](../kit/README.md) operational. `./afterkey prepare` builds the bridge and compiles both models. Queued takes share models until idle. Isolate writers with `--library DIR`. |
| 3 | `./afterkey test`, `./afterkey build-engine --test` and `./afterkey smoke` passed before handoff. The initial CLI and headless tests preceded app edits. Tested failed imports, cancellation, process interruption, retry, recovery, corrupt neighbours and pinned delivery. |
| 4 | Native menu bar uses Application Support/Afterkey/Native-v1 without HTTP. Python lab and React workbench stay separate via `./dev`. Tested two AAC imports, relaunch, selection during playback, visible panel timing, popover focus and drag pasteboard. Physical DAW drop pending. |
| 5 | Local ad hoc 0.2.0 build 1 and [DMG checks](../mac/Beta.md) passed including offline first conversion and reuse from a relocated copy. No valid signing identity found. Developer ID, notarization, clean-Mac Gatekeeper and permission to redistribute dependencies remain open. |

Keep JAX as the comparison baseline. Revisit repeated notes if missed attacks recur or require regular DAW edits. [Synthetic findings](../EXPERIMENTS.md#afterkeykit--complete-ensemble--january-1-2027) include the release shifts.

### Remaining checks and constraints

1. Verify audible playback and drag the selected MIDI into a DAW using the [two-take desktop check](../mac/README.md#reproduce-with-two-same-name-recordings) in a disposable DAW arrangement. App-scoped automation timed out on the menu bar and could not complete a cross-app drag.
2. Keep packaging local until signing, notarization and redistribution can be addressed. There is no active release workflow. The Swift HTTP adapter stays deferred.
