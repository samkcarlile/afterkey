# Afterkey for the macOS menu bar

Design proposal · 2027-01-01 · [Implementation plan and session handoff](menu-bar-coordinator.md)

## Drop audio in, drag MIDI out

Drop a voice memo on the menu bar, keep working in the DAW, then drag the resulting MIDI into the arrangement. To check a voicing, seek on the miniature piano roll and switch between the recording and the transcription.

**Agreed scope.** A native utility for this Mac, sharing the lab's local collection and server. Keep files internally, offer drag-out and Save As, and reuse identical audio. Default to Kasper. Retain Transkun on the server. Leave standalone distribution for later.

**Proposed v1.** The utility requests only the default Kasper ensemble. Comparisons, Transkun controls, alternate instruments, loops, annotations and region exports stay in the workbench. Defer library search, login launch, notifications and Finder extensions.

## Interaction

1. **Import.** Accept one or more local files on the closed menu bar icon. Highlight valid drops. Also offer a drop area and file picker. Prioritize Finder file URLs. Test temporary and promised files from Voice Memos separately. Explain the Finder fallback when needed.
2. **Process.** Keep DAW focus. Show activity on the icon and a quiet completion dot until next open. Inside, show queue position and actual stages from import through rendering. Process in order. Each failure gets its own Retry without blocking the batch.
3. **Deliver.** Drag the MIDI handle to Logic, Bitwig or Finder. The row menu offers Save As…, Reveal MIDI in Finder and Open in Workbench. If no notes were detected, explain that and offer the workbench.
4. **Audition.** Expand one row at a time. Start paused on Original. Scrub the roll and toggle Original/MIDI at the same playhead. Stop immediately on drag-out, collapse, row change, dismissal or quit. Reopening retains position without autoplay.

## Popover

Use a monochrome waveform flowing into three horizontal notes, a transient popover around 368 pt wide and no Dock icon. Favor system materials, tabular times and a mint accent. Support both appearances, increased contrast and reduced motion. Pair color with text or shape.

```text
  Afterkey                              •••
  ┌───────────────────────────────────────┐
  │       Drop audio or choose files      │
  └───────────────────────────────────────┘
  Queue                                   2
  Afternoon idea                 Rendering
  Take 04                     Queued · next
  ─────────────────────────────────────────
  Recent
  Sunday improvisation            MIDI ⠿  ⋯
  02:15  ·  494 notes
  ┌───────────────────────────────────────┐
  │  ━━  ━    ━━      │ ━━    ━━━    ━    │
  │   ━━    ━   ━━    │    ━   ━━         │
  │ ━━━    ━━━   ━━━  │ ━━━       ━━━━━   │
  └───────────────────────────────────────┘
  ▶  01:25 / 02:15    [ Original | MIDI ]
  ─────────────────────────────────────────
  Take 02                         MIDI ⠿  ⋯
  00:52  ·  276 notes
  ─────────────────────────────────────────
  Kasper Ensemble         Open Workbench ↗
```

- Emphasize the drop area when empty. Otherwise pin the active job and scroll up to ten recent full recordings. Hide synthetic and cropped experiments. Truncate long names in the middle and expose full names to VoiceOver and on hover.
- Keep drag, play, scrub and menu targets distinct. Show duration and note count. The expanded roll covers the whole take with stable pitch bounds, one-pixel minimum notes and a high-contrast cursor.
- While focused, Space toggles playback, 1 selects Original, 2 selects MIDI, X switches, arrows seek one second or five with Shift, ⌘S saves and Escape dismisses. Respect focused controls. The top menu offers Import…, Open Workbench, diagnostics and Quit.

## Architecture

### Native shell

Build a Swift package in `mac/` with a script producing an accessory .app. This Mac has macOS 15.8.3, Apple Silicon, Xcode and Swift 6.1.2. Target macOS 15. Use SwiftUI for content and AppKit for the status item, popover, file panels and drag operations. Prove the closed-icon drop early on hardware.

Separate the typed HTTP client, job and selection state, service controller and audition engine. Keep I/O and decoding off the main thread. Locate the checkout at build or first launch. Ignore generated binaries and local configuration.

### Service lifecycle

- Verify [FastAPI](../lab/api.py) on 127.0.0.1:18746 before sending files. Match service name, API major and an opaque collection ID stored locally. Attach if compatible. On mismatch, explain the conflict and leave the listener alone.
- If the port is free, launch the checkout's .venv Python on loopback with explicit working directory and FFmpeg paths. Bound startup waiting and private logs. Run workers on demand using the existing uv environments, JAX CPU and Rust decoder. Measure cold starts before considering a resident worker.
- Dismissal leaves jobs running. On quit with work pending, offer Finish and Quit or Cancel Quit. Stop only owned idle processes. Persist pending clip IDs privately. After a crash, reconcile published results before retrying. Unimported files may need another drop.
- Conversion runs without Vite. Open Workbench reuses a verified frontend or launches one on demand against the same API at `/?clip=ID`. The [dev wrapper](../dev) rejects a busy API port, so use a web-only launch when attached. Missing web tools must leave export usable.

### Data flow and API contract

Keep [lab/core.py](../lab/core.py) authoritative. Extend the [browser API](../web/API.md) without breaking existing clients. Paths below are relative to `/api`.

| Route | Native behavior and proposed changes |
|---|---|
| New GET `/health` | Return service, api_major, collection_id and readiness. Omit paths. |
| Existing POST `/clips` | Stream multipart file with basename. Never accept server-side paths. |
| Extend POST `/clips/{id}/run` | Send `{"configs":{"kasper":{}}}`. Return a job, reusing active work or completing immediately on a valid hit. |
| Extend GET `/jobs/{job}` | Preserve status and message. Add stage and exact result IDs by model. Poll only during work. |
| New GET `/recents` | Return bounded clip summaries, last use and default result availability. Refresh on open and completion. Offer Kasper for Transkun-only items. |
| Existing GET `/clips/{id}` | Load notes by returned result ID when expanded. Avoid choosing by modification time. |
| Existing GET under `/clips/{id}/` | Use `audio/original`, `audio/{resultID}` and `midi/{resultID}`. Keep valid MIDI available if audio rendering fails. |

Empty overrides preserve current cache keys. Today's defaults resolve to v0.7.0 s42 + s137, 0.5 s overlap, onset 0.4 and acoustic durations. Preserve resolved settings and version.

### Duplicates and storage

| Case | Expected behavior |
|---|---|
| Renamed identical file | Reuse the existing clip. Move it to the top with “Already transcribed”. A local upload may still occur. |
| Different metadata, identical decoded WAV | Reuse predictions. Publish exports for each distinct clip. Lossy re-encodes may differ. |
| Same file dropped while processing | Show the active job. Keep its queue position. Run inference once. |
| Changed settings or adapter | Use the matching cache key or run again. Preserve previous results. |
| Missing artifact or failed job | Repair from intact predictions first. Release failed reservations so Retry works. |

Reuse the existing `prepare` digest including range, kind and version. Extract one inference-key helper from `run` for canonical WAV, model, requested settings and adapter fingerprint. Serialize same-source imports, coalesce pending inference across clients and publish artifacts atomically. Keep one worker. Retain separate completion records for requests involving different model sets.

Keep `.lab/sources`, `.lab/clips` and `.lab/cache` authoritative. Store recent-use order separately from provenance. Older clips lack this metadata. Add an explicit full-recording flag for new clips and derive a fallback from start and source duration for old ones. Never auto-delete originals. Keep recordings, paths and IDs private.

### Drag-out and Save As

Before enabling drag, prepare a persistent named copy keyed by clip and result. Drag a real file URL with copy semantics. Never move canonical `notes.mid`. Sanitize the source stem, handle collisions and keep the copy after quit. Reveal opens this copy. Save As uses the standard overwrite prompt. Preserve the existing unquantized timing and 120 BPM convention.

### Audition

Load only the expanded clip's level-matched original and sampled grand WAVs. Schedule both on one AVFoundation clock. Drive the cursor from that clock. Crossfade gains without restarting playback. Seek both to the same frame. Pause safely on interruption or device change.

Use silent offline tests with identifiable attacks. Verify selected-source routing and alignment within one render block after fades, with no cumulative drift. Assert no active player survives dismissal or quit.

## Release test

From a fresh login with no terminal or browser open, launch the app and drop a voice-memo-style AAC file onto the closed icon. Drop a renamed copy during processing. Receive one result. Drag it into a DAW, save another copy, audition and switch mid-phrase, then close the popover and confirm silence. Relaunch and drop it again offline. Verify no inference, no duplicate row and the same MIDI bytes. Open the same clip in the workbench and verify Transkun is still available. Repeat with a corrupt file in a valid batch. Record evidence and any untested steps in the [phase ledger](menu-bar-coordinator.md).
