# Afterkey 0.1 private beta

Apple Silicon, macOS 15 or later. Open the DMG, drag Afterkey into
Applications, then open the app. This private build is ad hoc signed and
unnotarized. Gatekeeper may block it. Check the download with
`shasum -a 256 -c SHA256SUMS.txt` in the folder containing both files.

Choose **Download & Set Up** to get the Kasper ensemble from GitHub
(62 MiB). Wait for the piano test, then click **Get Started**. Drop audio
on the waveform in the menu bar, listen to the result and drag the MIDI
into your DAW. **Open Workbench** lets you loop and export a passage.
The beta uses Kasper alone. The checkout still offers both models.

After setup the app works offline. A cancelled or incomplete download
can be retried from the beginning. Use **Settings → Kasper Setup** to
check and repair the installation. Updates are manual. Quit Afterkey
and replace the app, keeping Application Support intact.

The beta uses its own loopback API and workbench at 127.0.0.1 on port
18747. The developer API stays on 18746. Quit other copies before use.
Verified models live in `~/Library/Application Support/Afterkey/Models`.
See [library selection](../docs/library.md) for existing Afterkey and
Keyframe libraries. A fresh installation activates a new stable library
unless a store override is present. Move an existing checkout collection
using the documented migration **before** first launch if you want to
keep using it. The beta never migrates a checkout automatically.

## Build and validate locally

Use an arm64 Mac with Swift 6, Git, curl, make, uv 0.8.22, Rust 1.89.0,
Node 24.10.0 and Bun 1.4.0. Run from the root.

```sh
uv python install 3.12.9
uv sync --frozen --python 3.12.9
(cd web && bun install --frozen-lockfile)
./mac/package 0.1.0 1
.venv/bin/python mac/test-package.py mac/.build/distribution/Afterkey.app
./mac/dmg
```

The package command defaults to the version and build above. It uses
the pinned Git revision, a locked Cargo build, separate Python wheel
targets and a file-only FFmpeg build. It fetches the upstream tree into
build storage if missing. The two release files land in
`mac/.build/images/`. See [third-party notices](Notices.md) and verify
redistribution permissions before sharing.

The service test copies the app to a temporary home, interrupts setup,
retries, and denies the service access to the checkout and external
network after setup. It checks import, transcription, rendered waveforms,
MIDI, persistence, the workbench and the signature. Add `--preinstalled`
to use a configured checkout's local weights instead of downloading.
The DMG script repeats the test from the mounted image. For an optional
LaunchServices check, quit all Afterkey instances and run
`swift mac/clean-launch.swift --standalone` with local weights and a
full FFmpeg installation.

## Private releases

Use **Actions → Private Mac beta → Run workflow** for a dry run.
A manual run never uploads the artifact or publishes. New version tags
such as `v0.1.0` must point to commits on the default branch's history.
Restrict creation of release tags to trusted maintainers. A tag build
must pass the checks before the separate publish job can create a
prerelease in the original private repository. The publish job rechecks
visibility, tag resolution and the checksum and never edits a release.
After the first authorized release, download both assets from Releases
and verify the checksum. Clean-Mac Finder and Gatekeeper testing remain
separate from runner checks.
