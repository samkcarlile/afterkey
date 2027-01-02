# AfterkeyKit local Mac build

This is an internal Apple Silicon build for macOS 15 or later. Keep it
local. It includes both Kasper models and a decoder that need redistribution
clearance. See [notices](Notices.md). No model download, Python service or
listening port is required at runtime.

## Build and test

Use a configured checkout with Xcode, Swift 6, Rust, the lab environment
and Salamander samples. Run the [Kasper setup and Core ML
export](../adapters/kasper/README.md#core-ml-investigation) for both members.
The package command expects the verified member 0 and 1 exports at
`adapters/kasper/.cache/s42.mlpackage` and `s137.mlpackage` respectively.
Keep the pinned weights and source checkout unchanged.

```sh
./mac/package 0.2.0 1
.venv/bin/python mac/test-package.py mac/.build/distribution/Afterkey.app
./mac/dmg
```

The version and build above are defaults for local testing. Packaging
checks the exported tensor hashes and MP3 checksums, builds the locked
Rust bridge, compiles both models and signs the nested binaries and app.
The first build fetches the pinned FFmpeg archive if missing. The local
Python environment assembles and tests the bundle. The installed app
contains no Python runtime.

The test copies the bundle to a temporary home, blocks outbound connections
and checkout reads, and exercises the app's headless smoke entry point
twice with the bundled piano sample. It checks the two WAV files, a MIDI
attack on middle C, result reuse and the signature. The DMG step mounts a
read-only image and repeats this test, then writes the image and
`SHA256SUMS.txt` under `mac/.build/native-images/`.

## Launch and update

The default build is ad hoc signed. For local testing with a configured
Developer ID Application identity, export `AFTERKEY_SIGN_IDENTITY` with the
identity name before both packaging and image creation. Neither command
submits for notarization. Gatekeeper approval on a clean Mac remains a
separate test.

Open the disk image, drag Afterkey into Applications and launch it. Drop a
recording onto the menu bar icon, audition the transcription and drag MIDI
into a DAW. The native library starts fresh at
`~/Library/Application Support/Afterkey/Native-v1`. Old Python libraries
remain separate. Quit before replacing the app. Keep the library to
preserve recordings and saved results.
