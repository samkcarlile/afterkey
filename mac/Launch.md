# Afterkey on this Mac

## Find your DMG

If you followed the [README](../README.md#create-the-dmg), press ⇧⌘G in
Finder and enter `~/Afterkey/mac/.build/releases/local`. If you cloned the
project elsewhere, open its folder, press ⇧⌘. to show hidden files, then
open **mac → .build → releases → local**.

Sort by **Date Modified** and open the newest completed version folder.
Ignore folders starting with `pending-`. If the build stopped, check the
last error in Terminal and see [build troubleshooting](Beta.md#troubleshooting).

## Install or update from a DMG

For a first install, follow the [installation guide](../README.md#install-the-app).
Keep this build private. See the [release runbook](Beta.md) for verification.

To update, let any transcriptions finish, then choose **⋯ → Quit Afterkey**.
Open the new DMG, drag **Afterkey** to **Applications** and choose **Replace**
if prompted. Eject the disk image and open Afterkey from Applications.
Replacing the app leaves your recordings and saved versions in place.

**Switching from `./mac/install`?** That installer puts a separate copy in
your personal Applications folder. In Finder, press ⇧⌘G and enter
`~/Applications` to find it. After confirming the new copy works, you can
move the old Afterkey app there to Trash. Keep the new copy in
`/Applications`. Both use the same library by default.

## Install or update from a checkout

Quit Afterkey from the menu bar first. From the configured checkout run

```sh
./mac/doctor
./mac/install
open "$HOME/Applications/Afterkey.app"
```

For later launches, press ⇧⌘G in Finder, enter `~/Applications` and
double-click Afterkey. Look for a waveform that flows into three horizontal notes in the menu bar.
You can also drag the installed app to the Dock for quick access.

The installer builds a release bundle, verifies the staged copy’s ad hoc
signature and replaces the installed Afterkey in one step. It never moves recordings.
Keep the configured checkout and installed dependencies in place. Rerun
`./mac/install` after moving the checkout or changing FFmpeg.

For a build without installation, use `./mac/build release` or `./mac/build`
for debug. Both write to the same hidden `mac/.build/Afterkey.app`. Use
`open -R mac/.build/Afterkey.app` to reveal that build in Finder.

### Upgrading from Keyframe

Quit older Keyframe or Afterkey builds before installing. Appearance
preferences carry over. Native recordings and completed versions live in
`~/Library/Application Support/Afterkey/Native-v1`. Back up that folder.
The Python lab and older libraries stay untouched. Reimport source audio
to create a native version. To test a separate native library set
`AFTERKEY_LIBRARY` to an absolute empty folder or an existing native library.
`PIANO_LAB_DATA` applies to the Python lab only.

## Use Afterkey

Drop local audio on the icon or click to import. For Voice Memos, drag to
Finder first. A promised file alone won’t work. Leave temporary files in
place until imported. Each row offers a MIDI grip, Save As and Reveal
for completed results. See [audition controls](Audition.md). For Transkun comparisons,
use the separate research workbench via `./dev` and import the take there.

With the panel open, press **⌘V** or choose **⋯ → Paste Audio** to start
transcription. You can copy one or more audio files from Finder or paste
embedded audio from an app that supplies a standard audio type. Plain text
paths and project-specific clipboard formats are unsupported. Afterkey
reads the clipboard only on paste. If importing embedded audio fails,
Retry uses the original snapshot even if you have since copied something else.

Open **⋯ → Settings** or press **⌘,**. Choose Dark (default), Light or
System and one of six accent colors. Changes save immediately. The preview
uses sample notes. Back or Escape returns to the recordings. Opening
Settings pauses playback while transcription continues.

The bottom note turns into three pulsing dots while processing. Reduce Motion keeps
the dots still. A dot in your accent color means the queue finished while
the panel was closed. Open the panel to clear it and check for any failures.

## If something goes wrong

- Diagnostics checks native library access and local engine assets.
  For checkout builds, run `./mac/doctor`, then `./afterkey prepare` to
  generate missing models and rebuild the decoder.
- Retry a failed job from its row. On restart the scheduler reconciles
  completed versions and resumes interrupted work from imported audio.
  Drop any files that had yet to import again.
- If a newer version completes while an earlier one is selected, Save
  and drag keep delivering the selected version. Choose **Select latest
  version** in the row menu to switch.
- See [synthetic integration tests](README.md#reproduce-with-two-same-name-recordings)
  for playback, DAW checks and performance.
