# Build your own Afterkey installer

You’ll need an Apple Silicon Mac running macOS 15 or later, an internet
connection and access to the project. This creates a disk image (DMG)
for your own Mac. Keep it [private](Redistribution.md).

Already have the DMG? [Install Afterkey](../README.md#install-the-app).

## 1. Prepare your Mac once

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

## 2. Get the project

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

## 3. Build your installer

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

In Finder, open the newest folder beginning with `0.2.0-`. Use the
**.dmg** file inside to [install Afterkey](../README.md#install-the-app).
The FFmpeg source ZIP is optional.

[Can’t find the DMG?](Launch.md#find-your-dmg) · [Build troubleshooting](Beta.md#troubleshooting)
