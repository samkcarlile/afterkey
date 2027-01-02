# Developing Afterkey

For a standalone Mac app, [build your own installer](mac/Build.md).
This guide covers running from the project folder, the browser workbench and tests.

## Setup

To run from source on Apple Silicon with macOS 15 or later, put these tools on your PATH.

- Xcode Command Line Tools with Swift 6, Git and curl
- uv with Python 3.12, Rust with Cargo, and FFmpeg with ffprobe
- Bun and Node.js 24 for the browser workbench

From the repository root, run these commands with an internet connection.

```sh
./setup
./afterkey prepare
./mac/doctor
```

Setup installs separate Python environments for the API and each model,
builds the Rust decoder, and downloads model weights and piano samples.
The native preparation step exports and compiles both Core ML models and builds the Rust bridge. The doctor checks the installation without opening any recordings.

### Install from the source folder

```sh
./mac/install
open "$HOME/Applications/Afterkey.app"
```

[Transcribe your first take](README.md#transcribe-your-first-take) with this build.

**Keep the checkout in place for this build.** The app installed by
`./mac/install` uses the decoder, models and samples in that folder.
Quit Afterkey before updating. See [launch and troubleshooting](mac/Launch.md)
or [upgrading from Keyframe](mac/Launch.md#upgrading-from-keyframe).

## Compare models or export a passage

The browser workbench has its own research library. See [model and sample credits](docs/assets.md)
for pinned versions and terms. To compare [Kasper](https://github.com/kasper0406/audio-to-midi)
and [Transkun V2](https://github.com/Yujia-Yan/Transkun), run `./dev` and open
[127.0.0.1:5173](http://127.0.0.1:5173). Press Ctrl-C to stop the servers.

Choose **Run both**, drag a region on the timeline and enable **Loop**.
Press **Space** to play and **1**, **2** or **3** to switch between the
original, Kasper and Transkun. Choose **Export MIDI** to save the selection.
[Workbench controls and playback details](docs/workbench.md)

## Command line

Use the [native CLI](kit/README.md) to exercise the same Swift workflow as
the app. Run `./afterkey test` for the fast headless suite or
`./afterkey run "/path/to/take.m4a"` for progress and result IDs.

For research, try both Python models on six seconds of synthetic piano or use your own file.

```sh
./piano bench --condition salamander.wav --start 43 --end 49 --label demo
./piano run "/path/to/take.m4a" --label take
```

Each command prints a run directory on its last line. Open the clip
subdirectory for `kasper.mid` and `transkun.mid`. See
[CLI workflows](AGENTS.md) for excerpts, reference MIDI and benchmarks.

## Storage and privacy

The menu bar stores original audio and versions in
`~/Library/Application Support/Afterkey/Native-v1`. Back it up separately.
The CLI defaults to `.lab/native`. The Python lab stores originals, annotations and results in the ignored
`.lab/` directory. **Back it up before deleting the checkout.** See
[library migration](docs/library.md) to move personal recordings to
Application Support or select a separate store with `PIANO_LAB_DATA`.

Use trusted files and keep the unauthenticated API and workbench on
loopback. Keep recordings, raw predictions and private reports out of Git.

## Development workflow

Use `./dev` for web changes with live updates. Restart it after editing the
Python API. For Swift changes, quit the debug copy, run `./mac/build` and
reopen `mac/.build/Afterkey.app`. SwiftPM reuses previous builds. Reserve
`./mac/package` and `./mac/dmg` for [standalone builds](mac/Beta.md).

| Directory | Contents |
| --- | --- |
| [kit/](kit/) | AfterkeyKit, native CLI and Rust bridge |
| [mac/](mac/) | Swift menu bar app and native tests |
| [web/](web/) | React workbench and browser playback |
| [lab/](lab/) | Python CLI, FastAPI service, audio processing and storage |
| [adapters/](adapters/) | Isolated Kasper and Transkun workers |
| [tests/](tests/) | Python tests for the backend and model integration |
| [baselines/](baselines/) | Curated synthetic benchmark results |

```sh
./afterkey test               # Fast AfterkeyKit tests
./afterkey build-engine --test # Rust bridge tests
./afterkey smoke              # Native CLI integration checks
./smoke                       # AfterkeyKit, Python and web checks
swift test --package-path mac # Menu bar tests
./smoke --models              # Repeat smoke checks and exercise both workers
```

See the [documentation index](docs/README.md) for API details, model
configuration, experiment results and engineering plans.

### Optional cleanup

Cleanup only runs when requested. Stop builds before cleaning. Add
`--dry-run` to any level to preview the selected paths and estimated size.

- `./clean` removes generated Swift, packaging and web build outputs.
- `./clean --caches` also clears local uv downloads. Installed dependencies
  remain usable. Future setup and package builds may need fresh downloads.
- `./clean --deep` also removes all three Python environments and
  `web/node_modules`. Quit the checkout app and stop dev services first,
  then run `./setup` before resuming development.

All levels leave `.lab`, user libraries, model weights, upstream trees
and release files under `mac/.build/images/` alone.
