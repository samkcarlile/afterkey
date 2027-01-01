# Menu bar implementation handoff

[Design](menu-bar-design.md) · [Repo instructions](../AGENTS.md) · [Setup](../README.md)

## Start a fresh coordinator session

Paste the following into a new Codex session in this checkout. Reuse it once per phase.

> Coordinate exactly one phase of the Keyframe macOS app. Read AGENTS.md, docs/menu-bar-design.md and docs/menu-bar-coordinator.md. Resume the first unfinished phase in the ledger using the latest handoff. Inspect the live checkout before editing. Spawn subagents for the independent assignments listed for that phase, give each explicit file ownership and keep integration and acceptance testing yourself. Implement the phase, run its checks and review the resulting changes. Preserve existing recordings and work. Update the ledger and handoff in docs/menu-bar-coordinator.md with evidence, blockers and the next starting point. Give me a short outcome and a paste-ready prompt for the next session. Do not implement later phases or commit without instruction.

## Ledger

| Phase | State | Exit evidence |
|---|---|---|
| 1. Shared backend | **Next** | Pending |
| 2. Native drop and queue | Waiting | Pending |
| 3. MIDI delivery | Waiting | Pending |
| 4. Audition | **Done** | [Offline alignment, lifecycle and native inspection](../EXPERIMENTS.md#2027-01-01--keyframe-phase-4) |
| 5. Everyday launch and release check | **Next** | Pending |

**Latest handoff · 2027-01-01 · Phase 4 complete.** Preserve all uncommitted Phases 1–3, including lab/jobs.py, tests/test_shared.py and the native package. No backend, worker or web edits in Phase 4.

- Added Playback, Audition, PianoRoll and Transport in mac/Sources/Keyframe and three matching test files for playback, audition and roll. App, Panel, Client and MIDIDrag were untracked. Their Phase 4 edits are applied locally and recorded in [a patch](keyframe-phase4.patch) to keep earlier work out of the commit. Do not reapply in this checkout.
- [Controls and setup](../mac/Audition.md) · [alignment, silence, both appearances, memory and limitations](../EXPERIMENTS.md#2027-01-01--keyframe-phase-4). Passed `./mac/build`, `codesign --verify mac/.build/Keyframe.app`, `swift test --package-path mac`, `KEYFRAME_DELIVERY_FIXTURE="$D" swift test --package-path mac` (all 17 with fixture) and `PIANO_LAB_DATA="$(mktemp -d)" ./smoke`. Test app and API stopped.
- **Start Phase 5** by inspecting the live package and the service identity check in Client. Split service lifecycle and packaging as assigned below. Test with disposable stores and projects. Carry Logic, Bitwig and direct Voice Memos separately. Keep Finder fallback. Reuse remains inferred from first-poll completion. Recheck drag during playback, physical output changes and VoiceOver where possible.

**Paste into the next session**

> Coordinate Phase 5 only of the Keyframe macOS menu bar app. Read AGENTS.md, docs/menu-bar-design.md, docs/menu-bar-coordinator.md, web/API.md, mac/README.md and mac/Audition.md. Preserve uncommitted Phases 1–3 and the applied Phase 4 integration. Delegate backend discovery, child lifecycle and workbench launch to one agent and packaging, diagnostics and clean-launch testing to another. Own integration, polish, documentation and release acceptance. Use isolated synthetic fixtures. Test Logic, Bitwig and direct Voice Memos separately where safe. Run native checks and smoke, record limitations, update the ledger and handoff, and commit only Phase 5 changes. Leave distribution deferred.

## Phase assignments and exit checks

**1 · Shared backend.** Agree on the JSON contract first. Agent A owns a test-store override, cache identity, artifact repair and publication in lab/core.py. Agent B owns service identity, recents and job coordination in lab/api.py and new service modules. Coordinator owns contract docs, integration tests and cross-client behavior. First write a failing test that counts worker calls for concurrent duplicate submissions.

Exit when two simultaneous identical submissions perform one inference, a renamed duplicate after restart performs zero, a settings change misses cache, missing MIDI is repaired, failures can retry and legacy clips still load. Test a mixed-model browser request alongside Kasper-only work. Run both actual models on synthetic audio and verify the returned result IDs. Save example responses without private data.

**2 · Native drop and queue.** Agent A owns the native HTTP client and job state. Agent B owns the AppKit status item and file-drop prototype. Coordinator establishes mac/ package, app bundle, SwiftUI popover and integration. Use a running API for this phase. Prove the closed-icon drop before investing in appearance.

Exit when the .app builds and launches, accepts a Finder drop while closed, accepts a batch via the picker, shows progress without stealing focus, handles a corrupt item and shows one recent row after repeat import. Use synthetic audio imported as a recording in an isolated test store to verify existing items appear. Record whether direct Voice Memos drag works. Provide exact build and test commands.

**3 · MIDI delivery.** Agent A owns named export copies, collision handling and Save As. Agent B owns outbound drag and its fixture harness. Coordinator integrates the row, keyboard access and Reveal, then checks destinations.

Exit when the exported MIDI matches the selected result, survives dismissal and relaunch, can be copied to Finder and imported by drag into a disposable DAW project. Test cancellation, repeated names and missing artifacts. Track Finder, Logic and Bitwig separately. If a target cannot be tested safely, record it as unverified and carry that check into Phase 5.

**4 · Audition.** Agent A owns synchronized audio playback and offline routing tests. Agent B owns the roll, time mapping and accessibility. Coordinator connects controls, shortcuts and lifecycle, checks both appearances and reviews memory usage.

Exit when seeking and switching preserve alignment, the roll follows playback, changing rows stops the old player and hiding or quitting produces silence. Record measured timing and the test method. Inspect synthetic-only screenshots. No unattended audible loops.

**5 · Everyday launch and release check.** Agent A owns backend discovery, child lifecycle and workbench launch. Agent B owns packaging scripts, diagnostic checks and a clean-launch test. Coordinator integrates, polishes, documents and runs the design's release test.

Exit when local startup works without a terminal, attaching to an existing backend leaves it intact, a foreign listener receives no files, offline conversion works and workbench links open the right clip. Test crash recovery, quit during work, port conflicts and a missing dependency. Recheck DAW targets, the full existing smoke suite and native tests. Record limitations explicitly. Distribution remains deferred.

## Close each session

- Review subagent changes and run the integrated path yourself.
- Run `./smoke` plus phase-specific checks. Use `./smoke --models` for worker changes. Keep test stores isolated from the personal .lab collection. Use silent synthetic fixtures and close only test processes you started.
- Replace **Latest handoff** with date, phase, files changed, commands and outcomes, evidence locations, unresolved checks and the next concrete action. Link longer notes if needed. Keep private details in .lab.
- Mark a phase **Done** only with evidence. Use **Partial** for blockers and resume that phase next session. Explicitly deferred target checks may advance with a Phase 5 reminder.
