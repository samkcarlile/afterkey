# AfterkeyKit migration plan

[Design](afterkeykit-design.md) · [Repo instructions](https://github.com/samkcarlile/afterkey/blob/main/AGENTS.md) · [Experiment log](https://github.com/samkcarlile/afterkey/blob/main/EXPERIMENTS.md)

**Leave the existing menu bar app untouched through phase 3.** The CLI is the first development client. The menu bar is the first release for musicians.

| Phase | Outcome |
|---|---|
| 1 · Compare the ensemble | Pick up the M4 experiment. Compare the full Core ML and JAX ensembles on complete takes. Bring noticeable musical changes to Sam for A/B review. |
| 2 · Build the CLI | Take a fixture through AfterkeyKit to MIDI. Agents can inspect notes, progress and errors from the shell in isolated libraries. |
| 3 · Test without the UI | Agents can reproduce queue failures, retry jobs and check which result gets exported through the CLI and Swift tests. |
| 4 · Connect the menu bar | Call the kit directly with a fresh library and no server. Use the desktop for playback, panel focus and dragging MIDI into a DAW. |
| 5 · Ship the Mac app | Reuse the DMG work for a signed, notarized build. Cover first launch and offline use. Resolve redistribution permissions before sharing. |

Later, serve the React workbench through an on-demand Swift HTTP adapter. The CLI can remain internal.

## Coordinator kickoff

> Read the design and resume from the first unfinished outcome in the checkout. Choose the implementation, delegation and checks. Keep Python as the research reference and leave its packaging paused. Record the outcome, open decisions and next starting point here.
