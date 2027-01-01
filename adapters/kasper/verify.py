"""Verify cached member contributions and decoded note equality from a worker output."""

import hashlib
import json
import sys
from pathlib import Path

from worker import decode_packed_with_backend, labels, np, resolve


def verify(result):
    assert [m["member"] for m in result["members"]] == ["s42", "s137"]
    members = []
    for m in result["members"]:
        raw = np.load(m["raw"])
        assert hashlib.sha256(raw).hexdigest() == m["sha256"]
        assert raw.shape[1] == 531 and np.isfinite(raw).all()
        members.append(raw)
    a, b = members
    assert not np.array_equal(a, b)
    mean = 0.5 * (a + b)
    assert hashlib.sha256(mean).hexdigest() == result["mean_sha256"]
    config, decoder = resolve(result["config"])
    if config["finger_release"]:
        mean = labels.build_finger_release_packed_probs(mean)
    notes = decode_packed_with_backend(
        mean[:, :355],
        duration_per_frame=0.02,
        config=decoder,
        decoder=config["decoder"],
    ).notes
    assert [
        (n.midi_key, n.onset_sec, n.offset_sec, n.midi_velocity) for n in notes
    ] == [(n["pitch"], n["start"], n["end"], n["velocity"]) for n in result["notes"]]
    print(
        f"Verified arithmetic mean of two distinct members. {len(notes)} notes, "
        f"{len(a)} frames, largest probability difference {np.max(np.abs(a - b)):.6f}."
    )


if __name__ == "__main__":
    verify(json.loads(Path(sys.argv[1]).read_text()))
