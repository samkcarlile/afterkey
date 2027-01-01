# Keyframe engineering roadmap · Phases 6–12

**A transcription is a permanent user document.** Opening an old take, seeing its notes and exporting its MIDI should still work after clearing caches, updating a model or reinstalling Keyframe.

Keyframe has grown from a transcription lab into a Mac app for everyday use. Keep the shared local backend, separate model environments, native audition and browser workbench. The goal is to make their responsibilities clear enough that a change in one place has predictable effects elsewhere.

The [first five phases](menu-bar-coordinator.md) are complete. This roadmap takes over from that handoff. It sets priorities and acceptance criteria. Choose the design, file boundaries and task breakdown against the live checkout.

## Progress

| Phase | Outcome | Status |
|---|---|---|
| 6 | Correct results and recoverable failures | Next |
| 7 | Durable transcription history | Pending |
| 8 | A library independent of the checkout | Pending |
| 9 | Clear Python backend responsibilities | Pending |
| 10 | Predictable Mac app lifecycle and delivery | Pending |
| 11 | Independently testable workbench workflows | Pending |
| 12 | Consistent model adapters and diagnostics | Pending |

## 6 · Correctness and regression coverage

The initial review was static. Confirm each finding against current behavior and capture the failure in a regression test where practical. Start with work that could lose an edit or deliver the wrong music.

| Risk | Expected behavior |
|---|---|
| Concurrent runs of the same model with different settings | The browser selects the exact IDs returned by its job, even when another client touches a newer result. A partial failure leaves successful results and usable MIDI accessible. |
| Two tabs edit the same flags | A stale save cannot silently erase another edit. Failed loading never looks like a safe empty list to overwrite. |
| Damaged MIDI or interrupted refresh | A truncated file that still starts with `MThd` is repairable from saved notes without inference. Readers never get notes, MIDI and audio from different revisions. |
| Export changed after preparation | Drag and Save As deliver the selected transcription while preserving any user-edited copy. |
| Stalled worker or broken recovery marker | Finish and Quit has a safe way out. One bad marker cannot prevent recovery of other jobs. |
| Broken input, manifest or link | Valid batch items and healthy recents remain usable. An explicit link to a missing clip never silently opens another recording. |

Keep fixes focused. The later phases should be able to rely on these tests while moving responsibilities around.

## 7 · Durable transcription history

Separate three concepts that currently overlap.

- A **recording** preserves the source and its identity across repeated imports.
- A **transcription** preserves a particular result, its notes, exportable MIDI, settings and model provenance. Keep earlier versions addressable when defaults change.
- A **cache** holds reproducible work such as inference intermediates and listening renders. Evicting it may cost time, never history.

Today the native recents list looks up the current default inference key. Editing an adapter can make an older take appear untranscribed even when its files survive. Both clients should distinguish the saved result from a new run available under today's defaults. Verify this with legacy data, changed fingerprints and an empty cache before moving any storage.

## 8 · A library independent of the checkout

Use a stable per-user home for everyday recordings, transcriptions, annotations and persistent exports. The natural macOS locations are `~/Library/Application Support/Keyframe/` for durable data and `~/Library/Caches/Keyframe/` for disposable work. Account for Kasper’s audio-derived probability files as well as the lab cache.

Keep experimental work in `.lab` and preserve explicit disposable stores. Define how the app, workbench and CLI identify the same collection. An installation from a different checkout must never silently switch the user's library.

Prove migration with synthetic copies of legacy collections, including mixed experimental and everyday material. Verify identities, annotations, MIDI and repeat runs. An interruption must allow safe resumption or rollback. Keep the source intact and make the destination clear before switching. Rehearsing migration and moving a personal library are separate decisions.

## 9 · Python backend boundaries

`lab/core.py` currently spans importing, storage, locking, worker execution, rendering and experiments. Give each responsibility a clear owner. The API and CLI should share the same rules for finding, validating, repairing and publishing a result. Job scheduling should coordinate work without needing to know the file layout.

Preserve existing entry points and benchmark reproducibility. Check that simultaneous requests still share inference, retries release failed work and a cache hit leaves historical results intact.

## 10 · Mac lifecycle and MIDI delivery

Make queue state, recovery, service ownership and termination understandable together. Distinguish an owned backend from one started elsewhere. Use explicit evidence of cache reuse instead of inferring it from the first poll.

Unify the guarantees behind drag, Reveal and Save As. Audition should fetch only the selected result’s notes. Verify responsive use with long histories, repeated imports, service interruptions and device changes. Preserve the successful Finder, Logic and Bitwig workflows.

## 11 · Browser workbench

Separate job reconciliation, annotation edits, imports and playback from the presentation in `web/src/app/App.tsx`. Give each workflow an independently testable boundary. Keep the existing visual design and keyboard behavior.

Changing one model result should leave unrelated audio and selections alone. Repairing audio for the same result should restore playback without reloading the page. Check synchronization across loop boundaries, source switches and selection export.

## 12 · Model adapters and diagnostics

Make the worker contract, validation, model versions and cache invalidation rules explicit. Distinguish changes to inference from changes to decoding, rendering or tooling. A damaged Kasper probability array should be detected and recoverable. Verify pinned upstream revisions consistently while preserving separate environments.

Diagnostics should tell the user which dependency, asset or cache needs attention without exposing private details. Document what to back up, what can be rebuilt and how to verify an upgrade. Use the existing synthetic benchmarks to check for unexpected changes in musical output.

## Boundaries

Keep model algorithms and defaults, the local HTTP architecture and the current visual design. Direct Voice Memos import remains deferred with Finder as the fallback. Standalone packaging, signing for distribution and notarization remain deferred too.

## Kickoff for a new session

> Coordinate Keyframe’s engineering roadmap in `docs/keyframe-engineering-roadmap.md`. Read `AGENTS.md`, inspect the checkout and start at the first unfinished phase. Work through Phases 6–12 in order, continuing across phase boundaries without routine approval stops. The old one-phase kickoff applies only to Phases 1–5.
>
> Use sub-agents freely for investigation, implementation, regression tests and independent review. Give parallel editors distinct ownership, agree on shared contracts and avoid duplicate inference. Own the architecture, integration, verification and final review yourself. Keep changes small and preserve unrelated work.
>
> Use isolated synthetic fixtures. Follow the repository’s checks for the surfaces you change, including the web instructions for UI work. Verify each phase against its outcomes, review the diff and commit coherent changes separately by phase. Update the progress table with evidence and leave a short handoff for anything unfinished. Record experiments in `EXPERIMENTS.md` without private material. Distinguish automated checks from manual acceptance.
>
> Preserve personal data and existing results. Ask before switching the live personal library or taking an irreversible action. If blocked, finish independent work and report the specific decision or evidence needed. Keep the deferred work out of scope.
