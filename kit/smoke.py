"""End-to-end CLI check with disposable synthetic files, no UI or listeners."""

import json
import os
import subprocess
import tempfile
from pathlib import Path

import mido

root = Path(__file__).resolve().parents[1]
cli = root / "kit/.build/debug/afterkey"


def run(*args, success=True, **env):
    process = subprocess.run(
        [cli, "--library", library, *args],
        check=False,
        stdout=subprocess.PIPE,
        text=True,
        timeout=180,
        env=os.environ | env,
    )
    events = [json.loads(line) for line in process.stdout.splitlines()]
    assert events and (process.returncode == 0) == success, events
    return events


with tempfile.TemporaryDirectory() as folder:
    tmp = Path(folder)
    library = tmp / "library"
    bad = tmp / "broken.wav"
    bad.write_bytes(b"broken")
    takes = []
    for start in (43, 24):
        take = tmp / f"{start}.wav"
        subprocess.run(
            [
                os.environ["AFTERKEY_FFMPEG"],
                "-v",
                "error",
                "-i",
                root / ".lab/suite/salamander.wav",
                "-ss",
                str(start),
                "-t",
                "6",
                take,
            ],
            check=True,
        )
        takes.append(take)

    batch = run("run", takes[0], bad, takes[1], takes[0], success=False)
    assert all(event["elapsedMS"] >= 0 for event in batch)
    assert [(e["event"], e["index"]) for e in batch if e["event"] != "job"] == [
        ("importing", 0),
        ("submitted", 0),
        ("importing", 1),
        ("error", 1),
        ("importing", 2),
        ("submitted", 2),
        ("importing", 3),
        ("submitted", 3),
    ]
    assert any(e.get("error") and e["file"] == bad.name for e in batch)
    # Match completions by ID, independently of order on stdout.
    done = {e["id"]: e for e in batch if e.get("stage") == "done"}
    first, second, duplicate = [
        done[e["id"]] for e in batch if e["event"] == "submitted"
    ]
    assert first == duplicate
    assert len([e for e in batch if e.get("stage") == "done"]) == 2
    assert not first.get("message") and not second.get("message")
    assert first["clip"] != second["clip"]
    clip = first["clip"]
    a = first["version"]["result"]
    assert len(run("notes", clip, a)[0]["notes"]) == 40
    assert run("submit", clip)[-1]["reused"]
    # Cancel from a second process, then interrupt a retry before publication.
    # Recovery must retain the retry ID and leave A deliverable.
    command = [cli, "--library", library]
    with subprocess.Popen(
        [*command, "refresh", clip], text=True, stdout=subprocess.PIPE
    ) as worker:
        ticket = json.loads(worker.stdout.readline())["id"]
        run("cancel", ticket)
        worker.communicate(timeout=90)
        assert worker.returncode != 0
        assert run("status", ticket)[0]["stage"] == "cancelled"

    with subprocess.Popen(
        [*command, "retry", ticket], text=True, stdout=subprocess.PIPE
    ) as worker:
        retry = json.loads(worker.stdout.readline())["id"]
        worker.terminate()
        worker.communicate(timeout=15)
    assert len(run("history", clip)[0]) == 1
    restored = run("recover")[-1]
    assert restored["stage"] == "done" and restored["id"] == retry
    b = restored["version"]["result"]
    assert a != b
    diff = run("compare", clip, a, b)[0]
    assert diff["matched"] == 40 and not diff["added"] and not diff["removed"]
    output = tmp / "five.mid"
    run("export", clip, a, output, "0", "5")
    midi = mido.MidiFile(output)
    assert 0 < midi.length <= 5 and any(m.type == "note_on" for m in midi)
    run("export", clip, b, output, success=False)
    history = run("history", clip)[0]
    assert [row["result"] for row in history] == [b, a]
    assert all(
        row["noteCount"] == 40 and row["engine"] == first["engine"] for row in history
    )

    # Break A's playback while B is newest. An empty runtime has neither
    # samples nor models. Repair should still report A as exportable.
    piano = library / "recordings" / clip / "versions" / a / "piano.wav"
    piano.write_bytes(b"broken")
    warning = run("repair", clip, a, success=False, AFTERKEY_ROOT=str(tmp))[-1]
    assert warning["stage"] == "partial"
    assert run("status", warning["id"])[0]["stage"] == "partial"
    retry = run("retry", warning["id"], success=False, AFTERKEY_ROOT=str(tmp))[-1]
    assert retry["stage"] == "partial" and retry["version"] == first["version"]
    assert warning["version"] == first["version"]
    run("export", clip, a, tmp / "whole.mid")
    fixed = run("retry", warning["id"])[-1]
    assert fixed["stage"] == "done" and not fixed.get("message")
    assert fixed["version"] == first["version"]
    assert piano.read_bytes().startswith(b"RIFF")
    # Transcription commands still succeed when the requested MIDI is available.
    (piano.parent.parent / b / "piano.wav").unlink()
    partial = run("submit", clip, AFTERKEY_ROOT=str(tmp))[-1]
    assert partial["stage"] == "partial" and partial["version"] == restored["version"]
    assert run("repair", clip, b)[-1]["stage"] == "done"
    assert run("history", clip)[0] == history
    assert run("recover") == [{"resumed": 0}]
    print(
        "Native batch, failure isolation, reuse, cancel, retry, recovery, pinned repair, comparison and selection passed."
    )
