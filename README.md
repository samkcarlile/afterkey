# Keyframe · local piano transcription laboratory

Compare piano recordings with a two-member JAX / Rust model and Transkun V2 on Apple Silicon. Audio, intermediate predictions and listening renders stay on this machine. [Experiment log](EXPERIMENTS.md) · [Agent workflows](AGENTS.md) · [Kasper](adapters/kasper/README.md) · [Transkun](adapters/transkun/README.md) · [Frontend](web/AGENTS.md)

[Mac menu bar app](mac/Launch.md) · [Menu bar design](docs/menu-bar-design.md) · [Phases 1–5](docs/menu-bar-coordinator.md) · [Engineering roadmap and kickoff for Phases 6–12](docs/keyframe-engineering-roadmap.md)

## Setup

This checkout is set up. For a fresh clone on macOS, have uv with Python 3.12, git, curl, FFmpeg with ffprobe, Rust / Cargo, Xcode Command Line Tools, Bun and Node 24 available. Run `./setup` once online to install isolated environments, build the native decoder and fetch pinned weights and single-note samples. No model server or cloud keys are needed.

## Mac menu bar app

After setup, run these commands from the checkout root. Quit Keyframe before updating.

```sh
./mac/install
open "$HOME/Applications/Keyframe.app"
```

The installer builds a release copy in `mac/.build/Keyframe.app` and installs it
in `~/Applications`. Keep this checkout in place for the backend and models.

Drag a recording from Finder onto
the menu bar icon. For Voice Memos, drag to Finder first. Drag the finished
MIDI into Logic Pro or Bitwig Studio. See [local launch and troubleshooting](mac/Launch.md).

See the [adapter contract and upgrade checks](docs/adapter-contract.md) for cache reuse and diagnostics.

## Library migration

The app, API and personal CLI commands share one store. An explicit
`PIANO_LAB_DATA` selects an isolated store. Without an override the checkout’s
`.lab` remains in use until you activate a copy. Stop Keyframe, the API and
any CLI writers first. Migration commands always target the current user’s
Application Support directory. For an isolated rehearsal set a temporary
`HOME` as well as a disposable source and `PIANO_LAB_DATA`. Back up the source and keep it intact.

1. Run `./piano library-copy .lab` to copy real imports including excerpts,
   source bytes, flags, saved versions, exports and recovery markers into
   `~/Library/Application Support/Keyframe/Library`. The command prints the
   destination and verified counts. Repeat after interruption with the same
   unchanged source. If files differ, preserve both trees and investigate.
2. Review the counts and destination before switching. The copy has its own
   collection UUID so a server on the original store cannot receive new drops.
   Recording and transcription IDs stay the same. No activation is necessary
   to keep working in the old collection.
3. Only when ready, run `./piano library-activate .lab` to verify the offline
   snapshot again and publish the sibling `active` marker. Restart the clients
   with no override. Check a saved take, flags and MIDI before updating from
   another checkout. For a temporary return to the source, start the desired
   process with `PIANO_LAB_DATA="$PWD/.lab"`. Later edits in the two stores
   are independent. Preserve both before any rollback.

Back up the entire Application Support/Keyframe directory after activation,
including the marker and user-edited exports. Synthetic benchmarks, sample banks
and experiment reports stay in the checkout’s ignored `.lab`. Inference,
Kasper frame probabilities and listening renders are disposable but private.
The activated library uses `~/Library/Caches/Keyframe`. Other stores use
their own `cache` directory. Older Kasper arrays may remain in
`adapters/kasper/.cache`. Cache eviction can require rebuilding listening
audio from saved notes. It never requires rerunning inference to export MIDI.

## Browser workbench

```sh
./dev
```

Open http://127.0.0.1:5173. The API listens on 127.0.0.1:18746. Override it with `PIANO_PORT=18747 ./dev`. Stop with Ctrl-C. For synthetic examples in a fresh collection, run `./piano bench` first. The first JAX run can spend tens of seconds compiling.

## Listening

1. Drop an M4A voice memo, WAV, FLAC, MP3 or another FFmpeg-readable recording. Pick a previous take from the header. Choose **Run both** or run one model. Use each settings button for overrides and the result selectors for previous experiments.
2. Click the timeline to seek. Drag a passage, enable **Loop**, or use **Loop 5s**. Press Space to play. Use **1** for original audio, **2** for Kasper MIDI or **3** for Transkun MIDI. Press **X** or click **Switch** to alternate between the original and the last MIDI source you heard. Zoom with the wheel and pan with Shift. The help button lists shortcuts.
3. Inspect the overlay or differences. Teal indicates a shared pitch onset within 50 ms. Violet and amber indicate a single model. Agreement alone cannot establish correctness. Double-click the piano roll to flag a wrong or missing note. Flags are review notes, separate from ground truth.
4. Choose **Export MIDI** for the selection or full result. MIDI uses a fixed 120 BPM time base with unquantized absolute timing. Set the DAW to preserve absolute time. Region export trims crossing notes and moves the start of the selection to zero.

Choose **Grand piano**, **Electric piano** or **Synth pluck** from the MIDI instrument menu above the roll. Select a MIDI source to hear it. The same sound applies to both models. The sampled grand is the default. The electric piano and pluck use browser-local Web Audio FM synthesis and filtered sawtooth synthesis. The first switch to either renders both parts in an OfflineAudioContext and caches them for the active session. Playback continues during preparation. The new sound fades in at the current position. This changes monitoring only. MIDI exports and benchmark scores are unaffected.

All three playback tracks use the same mono 44.1 kHz time base. The originals are retained byte-for-byte in the collection’s `sources` directory. The listening copy and both sampled Salamander renders target −24 integrated LUFS, with a 0.97 sample peak cap. Inference uses the unadjusted decoded input. Very peaky or silent material may miss the loudness target. A shared Web Audio clock starts the three buffers together. Switching ramps gains without changing the playback position. Sample attacks have leading silence trimmed. The synthesized alternatives match each grand render's RMS with peak headroom. Perceived loudness may vary across instruments. The grand renderer uses one velocity layer, velocity-dependent gain, nearest recorded key resampling and a short release. It ignores CC64, so key-release predictions may sound dry. For long sessions start with excerpts using `./piano import recording.m4a --start 120 --end 165`. Playback buffers and model inputs are held in memory.

## Assets and privacy

- Salamander Grand Piano V3 by Alexander Holm, distributed via [Tone.js](https://github.com/Tonejs/audio/tree/efd8296360f9526e379bfbe5c1698ff54d6a1d34/salamander), [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).
- FluidR3 GM by Frank Wen, CC BY 3.0, and Musyng Kite, [CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/), via [gleitz/midi-js-soundfonts](https://github.com/gleitz/midi-js-soundfonts/tree/044fab8e1456bfafc5776e86dfd6bb8697149aef). Single-note samples are trimmed, transposed and mixed locally. Retain attribution and applicable terms if distributing sample-derived material.
- Checkpoint and upstream code terms are separate. See each adapter before redistribution. The prototype is for local experimentation.
- Keep the servers bound to loopback. This is a single-user development app without authentication. Use trusted audio. See the library and cache locations below. Back up the collection and private annotations before clearing any generated data.
