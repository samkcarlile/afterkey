# AfterkeyKit design

[Migration plan](afterkeykit-plan.md) · [Engineering roadmap](https://github.com/samkcarlile/afterkey/blob/main/docs/afterkey-engineering-roadmap.md) · [Mac distribution](https://github.com/samkcarlile/afterkey/blob/main/docs/mac-distribution.md)

**Build the CLI first. Ship the menu bar first.** The CLI gives coding agents a fast way to exercise AfterkeyKit before any changes to the Mac app. The first release for musicians stays focused on one workflow. Drop a piano recording, audition the transcription against the original and drag MIDI into the DAW.

## Design goals

- **Musical quality.** Preserve the notes, timing and articulation that make a take useful in an arrangement.
- **Agent development speed.** Make meaningful nonvisual behavior easy to reproduce, inspect and compare without launching the app or taking over the desktop.
- **Reuse.** Give the CLI, Mac app and future workbench one Swift implementation of the recording-to-MIDI workflow.

## One core, three clients

The native menu bar and CLI call the same internal Swift package directly. Agents can exercise the transcription workflow in isolated processes without opening the panel or starting a server. The React workbench still uses the Python HTTP service and its own library. The dashed connections below show the proposed workbench migration.

```mermaid
flowchart TD
    CLI["Development CLI"] --> Kit["AfterkeyKit"]
    Menu["Mac menu bar"] --> Kit
    Web["React workbench · later"] -.-> HTTP["On-demand Swift HTTP server"]
    HTTP -.-> Kit
    Kit --> Library["Recordings, jobs and history"]
    Kit --> Engine["Core ML ensemble and Rust decoder"]
    Kit --> Audio["Audition and MIDI export"]
```

AfterkeyKit owns import, scheduling, inference, recovery and delivery of a specific result. Start with a fresh native library and leave existing Python libraries untouched. New recordings and results should survive cache cleanup and model updates.

## Runtime ownership

- `kit/Sources/AfterkeyKit` owns storage, job lifetimes, Swift Core ML inference,
  rendering, comparison and export. `kit/rust` bridges the pinned Kasper code.
  `kit/prepare` and the Kasper adapter handle model conversion at build time.
- `kit/Sources/afterkey` formats CLI input and JSON events. The Mac app owns
  drop and clipboard handling, visible queue rows, selection, playback and drag.
  Both observe `Scheduler.updates`. Closing an observer leaves its job running.
- One scheduler holds a filesystem lease. It serializes engine use and releases
  models on idle. Each submission persists its ticket before returning. Other
  processes can inspect snapshots and request cancellation by file. Recovery
  discovers unfinished tickets, including old menu bar markers. A standalone
  import creates a recording only. A crash between import and submission leaves
  the recording available to submit again.
- [Storage and recovery](library.md) keep result identity independent of the
  latest model or the availability of playback. [Local packaging](../mac/Beta.md)
  uses build-time Python tools. The resulting app runs offline.

## Headless development

An agent should be able to import a fixture, follow a job, inspect individual notes, export MIDI and compare two runs from the shell. Structured output, actionable errors and isolated libraries let agents repeat a failure or work in parallel. Keep the CLI thin so improvements exercise the same code musicians use.

Keep interaction state independent of the UI. Swift tests can exercise cancellation, retries and selection during playback without adding a command for every gesture. If a musician selects result A and result B finishes in the background, a test can confirm that export still delivers A. Reserve desktop time for the actual drag into a DAW, playback, layout and focus.

## Musical acceptance

Compare the full s42 + s137 Core ML ensemble with JAX on complete takes. Match window stitching, average probabilities before decoding and hold decoder settings steady. [Kasper’s app](https://github.com/kasper0406/PianoTranscriberApp#the-model) and [earlier M4 experiments](https://github.com/samkcarlile/afterkey/blob/main/adapters/kasper/README.md#core-ml-investigation) cover a single member.

Small differences are acceptable if the MIDI is equally useful. If a quiet voice disappears, repeated notes merge or a release spills into the next chord, give Sam the original passage and both MIDI versions to audition. Flag where to listen before accepting a noticeable change.

## Scope

Keep FFmpeg initially. Retain Python, JAX, Transkun and benchmarks for research. Reconsider Python packaging and notarization only if the ensemble comparison makes a Python release necessary.

Focus on piano. Keep Kasper-specific settings inside the engine so a future voice model can reuse import, jobs and export. Public SDK commitments and dedicated DAW integrations can wait.
