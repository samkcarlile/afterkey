# Afterkey engineering roadmap · Phases 6–12

> This roadmap describes the earlier Python-backed app. See the [AfterkeyKit plan](afterkeykit-plan.md) for current architecture and remaining checks.

**A transcription is a permanent user document.** Opening an old take, seeing its notes and exporting its MIDI should still work after clearing caches, updating a model or reinstalling Afterkey.

Afterkey has grown from a transcription lab into a Mac app for everyday use. Keep the shared local backend, separate model environments, native audition and browser workbench. The goal is to make their responsibilities clear enough that a change in one place has predictable effects elsewhere.

The [first five phases](menu-bar-coordinator.md) are complete. This roadmap takes over from that handoff. It sets priorities and acceptance criteria. Choose the design, file boundaries and task breakdown against the live checkout.

## Engineering principles

- Give each decision one owner. Keep dependencies explicit and let the API, CLI and Mac app share the same rules for durable data.
- Keep business logic independent of presentation. A test should be able to exercise job completion or an edit conflict without drawing a window.
- Make invalid states difficult to represent. For example, a transcription can have valid MIDI while its listening render is unavailable. Carry that distinction through to the controls.
- Keep permanent data separate from anything a cleanup routine can evict.
- Prefer small, cohesive modules and straightforward interfaces. Add abstractions when they simplify a real workflow.
- Protect observable behavior with regression tests before moving responsibilities.

The layouts below illustrate ownership. Choose the simplest design that meets the outcomes, and depart from the examples when the existing code or a better design warrants it.

## Progress

| Phase | Outcome | Status |
|---|---|---|
| 6 | Correct results and recoverable failures | Implemented · smoke, Swift and browser checks |
| 7 | Durable transcription history | Implemented · legacy history and exact-link checks |
| 8 | A library independent of the checkout | Implemented · isolated migration and service checks |
| 9 | Clear Python backend responsibilities | Implemented · concurrency tests and eight baseline comparisons |
| 10 | Predictable Mac app lifecycle and delivery | Implemented · native release, offline audition and delivery fixtures |
| 11 | Independently testable workbench workflows | Implemented · 25 Bun tests and named browser session |
| 12 | Consistent model adapters and diagnostics | Implemented · model smoke, diagnostics, decoder reuse and eight unchanged baselines |

## 6 · Correctness and regression coverage

The initial review was static. Confirm each finding against current behavior and capture the failure in a regression test where practical. Start with work that could lose an edit or deliver the wrong music.

| Risk | Expected behavior | Review starting points |
|---|---|---|
| Concurrent runs with different settings | The browser selects the exact IDs returned by its job, even when another client touches a newer result. A partial failure leaves successful results and usable MIDI accessible. | [Browser job selection](../web/src/app/App.tsx#L417), [job results](../lab/jobs.py#L27) |
| Two tabs edit the same flags | A stale save cannot silently erase another edit. A failed load never looks like a safe empty list to overwrite. | [Editor](../web/src/app/App.tsx#L404), [annotation API](../lab/api.py#L183) |
| Damaged MIDI or interrupted refresh | A truncated file that still starts with `MThd` is repairable from saved notes without inference. Readers never get notes, MIDI and audio from different revisions. | [Validation](../lab/core.py#L268), [publication](../lab/core.py#L317), [native checks](../mac/Sources/Afterkey/MIDIExport.swift#L25) |
| Export changed after preparation | Drag and Save As deliver the selected transcription while preserving any user-edited copy. | [Drag source](../mac/Sources/Afterkey/MIDIDrag.swift#L70), [delivery](../mac/Sources/Afterkey/Delivery.swift#L29) |
| Stalled worker or broken recovery marker | Finish and Quit has a safe way out. One bad marker cannot prevent recovery of other jobs. | [Termination](../mac/Sources/Afterkey/App.swift#L115), [recovery](../mac/Sources/Afterkey/Queue.swift#L45), [polling](../mac/Sources/Afterkey/Queue.swift#L181) |
| Broken input, manifest or link | Valid batch items and healthy recents remain usable. An explicit link to a missing clip never silently opens another recording. | [Selection and upload](../web/src/app/App.tsx#L61), [recents](../lab/api.py#L100) |

Keep fixes focused. The later phases should be able to rely on these tests while moving responsibilities around.

## 7 · Durable transcription history

Separate three concepts that currently overlap.

- A **recording** preserves the source and its identity across repeated imports.
- A **transcription** preserves a particular result, its notes, exportable MIDI, settings and model provenance. Keep earlier versions addressable when defaults change.
- A **cache** holds reproducible work such as inference intermediates and listening renders. Evicting it may cost time, never history.

For example, one take might have three saved interpretations.

```text
Recording · Evening study
├── Original audio and recording-level annotations
├── Result A · Kasper ensemble, original defaults
├── Result B · Kasper ensemble, adjusted onset threshold
└── Result C · Transkun, noext checkpoint
```

Each result carries its own identity, notes, MIDI and provenance, including the effective settings and model version. A and B may share cached probabilities. Deleting those probabilities must leave both results usable. A link to B should still open B after a new default is introduced. Decide explicitly which result to show when no version is requested.

Today the native recents list looks up the current default inference key. Editing an adapter can make an older take appear untranscribed even when its files survive. Both clients should distinguish the saved result from a new run available under today's defaults. Verify this with legacy data, changed fingerprints and an empty cache before moving any storage.

## 8 · A library independent of the checkout

Use a stable per-user home for everyday recordings, transcriptions, annotations and persistent exports. The natural macOS locations are `~/Library/Application Support/Afterkey/` for durable data and `~/Library/Caches/Afterkey/` for disposable work. Account for Kasper’s audio-derived probability files as well as the lab cache.

One possible layout groups files by what must survive an upgrade.

```text
~/Library/Application Support/Afterkey/
├── Library/
│   ├── Recordings/       Original audio and stable identities
│   ├── Transcriptions/   Saved versions, notes, MIDI and provenance
│   └── Annotations/      User observations and edits
├── Exports/              Persistent named copies for drag and Reveal
└── State/                Collection identity and pending work

~/Library/Caches/Afterkey/
├── Inference/            Reusable model outputs and frame probabilities
└── Renders/              Reproducible listening audio
```

Treat the library as the backup priority. Respect user edits to exported copies and leave files saved to user-chosen locations alone. Cache contents can still reveal private musical material even when they are safe to regenerate.

Keep experimental work in `.lab` and preserve explicit disposable stores. Define how the app, workbench and CLI identify the same collection. An installation from a different checkout must never silently switch the user's library.

Prove migration with synthetic copies of legacy collections, including mixed experimental and everyday material. Verify identities, annotations, MIDI and repeat runs. An interruption must allow safe resumption or rollback. Keep the source intact and make the destination clear before switching. Rehearsing migration and moving a personal library are separate decisions.

## 9 · Python backend boundaries

`lab/core.py` currently spans importing, storage, locking, worker execution, rendering and experiments. Give each responsibility a clear owner. The API and CLI should share the same rules for finding, validating, repairing and publishing a result. Job scheduling should coordinate work without needing to know the file layout.

An illustrative split keeps the entry points thin.

```text
lab/
├── api.py                 HTTP contracts and error translation
├── jobs.py                Scheduling, deduplication and progress
├── storage/
│   ├── recordings.py      Source identity and import
│   ├── results.py         History, validation and publication
│   └── cache.py           Reuse and eviction
├── transcription/
│   ├── workers.py         Adapter requests and process lifecycle
│   └── pipeline.py        Inference, decoding and rendering decisions
├── audio.py               Audio and MIDI operations
└── experiments/           Benchmarks, comparisons and reports
```

The CLI, jobs and experiments can all call the same transcription workflow. That workflow can use storage and worker interfaces without importing HTTP or benchmark code. Keep locking decisions near the data they protect so a new caller inherits the same consistency guarantees.

Preserve existing entry points and benchmark reproducibility. Check that simultaneous requests still share inference, retries release failed work and a cache hit leaves historical results intact.

## 10 · Mac lifecycle and MIDI delivery

Make queue state, recovery, service ownership and termination understandable together. Distinguish an owned backend from one started elsewhere. Use explicit evidence of cache reuse instead of inferring it from the first poll.

The current Swift types already suggest useful boundaries.

| Owner | Responsibility |
|---|---|
| Status item and panel | Present state and forward user intent. Dismissing the panel stops audition while transcription continues. |
| Queue and pending work | Own transitions, retries and recovery. Distinguish an unimported file from a submitted job that can be resumed. |
| Service controller and client | Manage owned processes, verify collection identity and translate API responses. Leave attached services running on quit. |
| Audition and transport | Own the active take, playback clock and response to interruptions. The roll displays that clock. |
| Delivery and export | Resolve the selected version and keep its bytes consistent across destinations. |

Unify the guarantees behind drag, Reveal and Save As. Audition should fetch only the selected result’s notes. Verify responsive use with long histories, repeated imports, service interruptions and device changes. Preserve the successful Finder, Logic and Bitwig workflows.

## 11 · Browser workbench

Separate job reconciliation, annotation edits, imports and playback from the presentation in `web/src/app/App.tsx`. Give each workflow an independently testable boundary. Keep the existing visual design and keyboard behavior.

For example, the session could compose a handful of focused workflows.

```text
web/src/app/
├── App.tsx                       Library navigation and top-level layout
├── Session.tsx                   Active recording and selected versions
├── hooks/
│   ├── useTranscription.ts       Job progress and result selection
│   ├── useAnnotations.ts         Edits, saving and conflicts
│   ├── usePlayback.ts            Transport lifetime and track readiness
│   └── useRecordingImport.ts     Batch progress and per-file outcomes
└── components/                   Controls, dialogs and session views
```

Keep the audio clock in the transport. Let React coordinate its lifetime and display its state. Keep decisions such as how to merge partial job results testable without React, and avoid duplicating the same selection in several hooks.

Changing one model result should leave unrelated audio and selections alone. Repairing audio for the same result should restore playback without reloading the page. Check synchronization across loop boundaries, source switches and selection export.

## 12 · Model adapters and diagnostics

Make the worker contract, validation, model versions and cache invalidation rules explicit. Distinguish changes to inference from changes to decoding, rendering or tooling. A damaged Kasper probability array should be detected and recoverable. Verify pinned upstream revisions consistently while preserving separate environments.

Use the earliest affected stage to reason about reuse. These examples describe new work. Previously saved results remain available in every case.

| Change | Expected impact |
|---|---|
| Different input audio, weights, preprocessing or inference settings | Recompute affected predictions and their downstream outputs. |
| Kasper decoder threshold changes | Reuse compatible frame probabilities and regenerate notes, MIDI and listening audio. |
| Listening instrument or renderer changes | Rebuild affected audio while preserving notes and MIDI. |
| Diagnostics, documentation or unrelated setup tooling changes | Keep compatible cached work. |

Record enough provenance to explain a cache decision. Only promise reuse at stages the adapter actually exposes.

Diagnostics should tell the user which dependency, asset or cache needs attention without exposing private details. Document what to back up, what can be rebuilt and how to verify an upgrade. Use the existing synthetic benchmarks to check for unexpected changes in musical output.

## Boundaries

Keep model algorithms and defaults, the local HTTP architecture and the current visual design. Direct Voice Memos import remains deferred with Finder as the fallback. Standalone packaging, signing for distribution and notarization remain deferred too.

## Kickoff for a new session

> Coordinate Afterkey’s engineering roadmap in `docs/afterkey-engineering-roadmap.md`. Read `AGENTS.md`, inspect the checkout and start at the first unfinished phase. Work through Phases 6–12 in order, continuing across phase boundaries without routine approval stops. The old one-phase kickoff applies only to Phases 1–5. Treat the example layouts as guidance and choose boundaries that fit the code.
>
> Use sub-agents freely for investigation, implementation, regression tests and independent review. Give parallel editors distinct ownership, agree on shared contracts and avoid duplicate inference. Own the architecture, integration, verification and final review yourself. Keep changes small and preserve unrelated work.
>
> Use isolated synthetic fixtures. Follow the repository’s checks for the surfaces you change, including the web instructions for UI work. Verify each phase against its outcomes, review the diff and commit coherent changes separately by phase. Update the progress table with evidence and leave a short handoff for anything unfinished. Record experiments in `EXPERIMENTS.md` without private material. Distinguish automated checks from manual acceptance.
>
> Preserve personal data and existing results. Ask before switching the live personal library or taking an irreversible action. If blocked, finish independent work and report the specific decision or evidence needed. Keep the deferred work out of scope.
