# Library migration and backups

The native menu bar uses `~/Library/Application Support/Afterkey/Native-v1`. Quit the app and back up this entire folder separately. The native CLI uses `.lab/native` by default. The migration commands below apply only to Python research libraries and earlier app builds.

## Native storage and recovery

Keep the original bytes (`source`), recording metadata and every version’s
`result.json` and `notes.mid`. The content hash identifies the recording.
Each successful inference publishes a separate version before rendering.
A `partial` job still has exportable MIDI. Use its result ID for export.
`retry JOB` on a partial job and `repair CLIP RESULT` use those exact notes.
The SDK reads older `done` snapshots with warnings as `partial` without
rewriting them.
A normal submit prefers the newest compatible engine revision. Only request
a refresh when a new transcription is wanted.

For older results without a MIDI checksum, existing MIDI must match the
saved notes byte for byte. A conflict blocks export (including selections),
repair and recovery of that result. Keep both files and check the backup.
Missing MIDI can still be rebuilt from the notes.

The inference, listening and piano WAVs can be regenerated. Reimport the
identical file to restore lost source bytes. New WAVs have checksums.
Older WAVs have only format and length checks. Recent and version summaries
are disposable indexes. Job snapshots support recovery and cross-process
inspection. Keep the whole folder for backup, including any damaged source
preserved during reimport. Restore lost immutable notes from backup.

## Legacy Python library

**Upgrading from Keyframe?** Keep the original folders in place. Afterkey
uses an existing `~/Library/Application Support/Keyframe/active` marker
and the matching `~/Library/Caches/Keyframe` cache. An unfinished copy
resumes in its original directory. If both markers exist, Afterkey checks
its own first. Back up the entire active Application Support folder.
An existing checkout library in `.lab` needs no change.

## Move a checkout library to Application Support

The legacy app, API and personal Python CLI commands share one store. An explicit
`PIANO_LAB_DATA` selects an isolated store. Without an override the checkout’s
`.lab` remains in use until you activate a copy. Stop Afterkey, the API and
any CLI writers first. Migration commands always target the current user’s
Application Support directory. For an isolated rehearsal set a temporary
`HOME` as well as a disposable source and `PIANO_LAB_DATA`. Back up the source and keep it intact.

1. Run `./piano library-copy .lab` to copy real imports including excerpts,
   source bytes, flags, saved versions, exports and recovery markers into
   `~/Library/Application Support/Afterkey/Library`. The command prints the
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

Back up the entire Application Support/Afterkey directory after activation,
including the marker and user-edited exports. Synthetic benchmarks, sample banks
and experiment reports stay in the checkout’s ignored `.lab`. Inference,
Kasper frame probabilities and listening renders are disposable but private.
The activated library uses `~/Library/Caches/Afterkey`. Other stores use
their own `cache` directory. Older Kasper arrays may remain in
`adapters/kasper/.cache`. Cache eviction can require rebuilding listening
audio from saved notes. It never requires rerunning inference to export MIDI.
