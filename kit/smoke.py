"""End-to-end CLI check with disposable synthetic files, no UI or listeners."""

import json
import os
import subprocess
import tempfile
from pathlib import Path

import mido

root = Path(__file__).resolve().parents[1]
cli = root / "kit/.build/debug/afterkey"


def run(*args, success=True):
    process = subprocess.run(
        [cli, "--library", library, *args],
        check=False,
        stdout=subprocess.PIPE,
        text=True,
        timeout=180,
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

    batch = run("run", takes[0], bad, takes[1], success=False)
    assert any("error" in event for event in batch)
    first, second = [event for event in batch if event.get("stage") == "done"]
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
    assert len(run("history", clip)[0]) == 2
    assert run("recover") == [{"resumed": 0}]
    print(
        "Native batch, failure isolation, reuse, cancel, retry, recovery, comparison and selection passed."
    )
