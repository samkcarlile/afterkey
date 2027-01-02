<h1 align="center">
  <img src="docs/afterkey.png" width="128" height="128" alt="">
  <br>
  Afterkey
</h1>

Turn a piano recording into MIDI. Drop a take on the menu bar, compare
the piano preview with your recording, then drag the MIDI into Logic Pro,
Bitwig Studio or another music app.

**Apple Silicon (M-series) · macOS 15 or later**

Afterkey works offline. Your recordings stay on your Mac.

<p align="center">
  <img src="docs/afterkey-menu-bar.png" width="440" alt="Afterkey’s dark menu bar panel with a piano roll, Original and MIDI playback controls, and MIDI drag handles for three recent takes">
</p>

## Install the app

There’s no public download yet. **[Build your own installer](mac/Build.md)**
to create a DMG for personal use. If you already have one, start here.

1. Quit any running copy of Afterkey and double-click the **.dmg** file.
2. Drag **Afterkey** onto **Applications**. Once copying finishes, eject
   **Afterkey Local** in Finder.
3. Open **Applications** (⇧⌘A in Finder) and double-click **Afterkey**.
   Look for the waveform icon in the menu bar at the top of your screen.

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

## Storage and privacy

Afterkey needs no account or API key. It saves recordings and transcriptions
in `~/Library/Application Support/Afterkey/Native-v1`.
[Back up your library](docs/library.md) before moving to another Mac.

## License and model credits

Afterkey’s original source code is [MIT licensed](LICENSE). Artwork,
screenshots, third-party code, models and samples have separate terms.
The app includes Kasper’s piano transcription models and decoder.
Keep builds private pending [redistribution permission](mac/Redistribution.md).

[Credits and licenses](mac/Notices.md) · [Development](DEVELOPMENT.md) · [All docs](docs/README.md)
