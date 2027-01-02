<h1 align="center">
  <img src="docs/afterkey.png" width="128" height="128" alt="">
  <br>
  Afterkey
</h1>

Turn a piano recording into MIDI on an Apple Silicon Mac. Drop a take on the
menu bar, listen to the transcription alongside the original, then drag the
MIDI into Logic Pro, Bitwig Studio or another music app.

**You need an Apple Silicon Mac (M-series chip) running macOS 15 or later.**
Check **Apple menu → About This Mac**. Afterkey works offline once installed.
Your recordings stay on your Mac. Afterkey needs no account or API key.

[Create the DMG](#create-the-dmg) · [Install the app](#install-the-app) · [Transcribe your first take](#transcribe-your-first-take) · [All docs](docs/README.md)

<p align="center">
  <img src="docs/afterkey-menu-bar.png" width="440" alt="Afterkey’s dark menu bar panel with a piano roll, Original and MIDI playback controls, and MIDI drag handles for three recent takes">
</p>

## Create the DMG

Build the installer on your Mac with an internet connection. There’s no
public download yet. Keep builds [private](mac/Redistribution.md).
Already have the DMG? [Install the app](#install-the-app).

### 1. Prepare your Mac once

1. Install **Xcode** from the Mac App Store. Open it, finish setup and select
   your Xcode version in **Xcode → Settings → Locations → Command Line Tools**.
2. Install [Homebrew](https://brew.sh/) and follow its **Next steps**.
   Install [Rust](https://rust-lang.org/tools/install/) with the default options.
3. Open **Terminal** with Spotlight (⌘Space). Paste this block and press
   Return. Wait for each block to finish before starting the next.

```sh
brew install uv ffmpeg oven-sh/bun/bun &&
rustup component add rust-docs &&
uv python install 3.12
```

### 2. Get the project

Already cloned Afterkey? Type `cd` followed by a space, drag the project
folder into Terminal, press Return and skip to step 3.

Otherwise, run this in the same window with access to the
[repository](https://github.com/samkcarlile/afterkey). The build needs Git
history, so GitHub’s **Download ZIP** won’t work.

```sh
cd "$HOME" &&
git clone https://github.com/samkcarlile/afterkey.git Afterkey &&
cd Afterkey
```

### 3. Build your installer

Stay logged in and paste this block into the same window. It downloads
the models and samples, tests the app and opens Finder when done.
No Apple Developer account is needed.

```sh
./setup &&
./afterkey prepare &&
./piano fixtures &&
./mac/build-audio &&
./mac/release 0.2.0 &&
open mac/.build/releases/local
```

In Finder, open the newest folder beginning with `0.2.0-`.
[Can’t find the DMG?](mac/Launch.md#find-your-dmg)

## Install the app

1. Quit any running copy from **⋯ → Quit Afterkey**.
2. Double-click the **.dmg** file. You can ignore the FFmpeg source ZIP.
3. Drag **Afterkey** onto **Applications**. Once copying finishes, eject
   **Afterkey Local** in Finder.
4. Press ⇧⌘A in Finder to open **Applications**. Double-click **Afterkey**
   and look for the waveform icon in the menu bar at the top of your screen.

You can now quit Terminal. The app runs on its own.
[Updates and troubleshooting](mac/Launch.md)

## Transcribe your first take

1. Drag a WAV, M4A, FLAC or MP3 file onto the menu bar icon, or click it
   and choose **⋯ → Import…**. For Voice Memos, drag to Finder first.
2. Click the finished recording. The first transcription may take longer
   while your Mac prepares the models.
3. Press **Space** to play or pause, **1** for the original and **2** for
   the MIDI piano preview. [More controls](mac/Audition.md)
4. Drag the MIDI handle into your music app or choose **⋯ → Save As…**
   on the recording. If prompted, preserve absolute timing to keep the
   notes aligned with the recording.

## Setup

**For developers.** Skip this section if you installed the DMG.
To run from source, put these tools on your PATH.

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

[Transcribe your first take](#transcribe-your-first-take) with this build.

**Keep the checkout in place for this build.** The app installed by
`./mac/install` uses the decoder, models and samples in that folder.
Quit Afterkey before updating. See [launch and troubleshooting](mac/Launch.md)
or [upgrading from Keyframe](mac/Launch.md#upgrading-from-keyframe).

## Compare models or export a passage

The Python research library is separate. To compare Kasper and Transkun V2, run `./dev` and open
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

## License and model credits

Afterkey’s original source code is licensed under the [MIT License](LICENSE).
The grant excludes artwork and screenshots. Third-party code, model weights
and piano samples remain subject to their own terms.

Afterkey uses [Kasper audio-to-midi](https://github.com/kasper0406/audio-to-midi)
for menu bar transcription and offers [Transkun V2](https://github.com/Yujia-Yan/Transkun)
in the workbench. See [sample credits and model terms](docs/assets.md) for
pinned versions and redistribution notes.

Setup downloads the models separately. The standalone Mac app bundles
both converted Kasper members and the Rust decoder. The [pinned version of Kasper](adapters/kasper/README.md)
doesn’t specify redistribution terms. Keep builds private until
[redistribution permissions](mac/Notices.md)
are confirmed.

## Development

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
