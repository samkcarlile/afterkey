"""Exercise the frame cache without loading JAX or any real material."""

import os
from pathlib import Path

import numpy as np
import pytest

from adapters.kasper import probabilities


@pytest.fixture
def predict(tmp_path, monkeypatch):
    calls = []
    samples = np.zeros((2, 16000), dtype=np.float32)

    def fake(models, samples, member, overlap):
        calls.append(member)
        return np.full((50, 531), 0.5, dtype=np.float32)

    monkeypatch.setenv("KEYFRAME_PROBABILITIES", str(tmp_path))
    monkeypatch.setattr(probabilities, "predict", fake)

    def run(member="s42", overlap=0.5, revision="current"):
        return probabilities.member_frames({}, samples, member, overlap, revision)

    return samples, calls, run


@pytest.mark.parametrize(
    "damage", ["truncated", "shape", "nan", "bit_flip", "missing_checksum"]
)
def test_corruption_recomputed_atomically(damage, predict):
    _, calls, run = predict
    expected, entry = run()
    path = Path(entry["raw"])
    assert not entry["cached"]
    assert run()[1]["cached"]
    if damage == "missing_checksum":
        path.with_suffix(".sha256").unlink()
    elif damage == "truncated":
        path.write_bytes(path.read_bytes()[:64])
    elif damage == "bit_flip":
        data = bytearray(path.read_bytes())
        data[-4] ^= 1
        path.write_bytes(data)
    else:
        damaged = expected.copy()
        damaged[0, 0] = np.nan
        np.save(path, damaged[:1] if damage == "shape" else damaged)
    with path.open("rb") as old:
        actual, repaired = run()
        assert path.stat().st_ino != os.fstat(old.fileno()).st_ino
    assert not repaired["cached"]
    assert run()[1]["cached"]
    assert calls == ["s42", "s42"]
    np.testing.assert_array_equal(actual, expected)


def test_input_member_overlap_and_revision_affect_frame_cache(predict):
    samples, calls, run = predict
    run()
    run(member="s137")
    run(overlap=1.0)
    run(revision="upgrade")
    assert run()[1]["cached"]
    samples[0, 0] = 0.1
    run()
    assert calls == ["s42", "s137", "s42", "s42", "s42"]


@pytest.mark.parametrize(
    "bad",
    [
        np.empty((49, 531), np.float32),
        np.zeros((50, 531), np.float64),
        np.full((50, 531), np.nan, np.float32),
        np.full((50, 531), 1.1, np.float32),
    ],
)
def test_bad_predictions_never_published(tmp_path, predict, bad, monkeypatch):
    _, _, run = predict
    monkeypatch.setattr(probabilities, "predict", lambda *args: bad)
    with pytest.raises(ValueError):
        run()
    assert not list(tmp_path.iterdir())


def test_interruption_between_array_and_checksum_is_recoverable(predict, monkeypatch):
    _, calls, run = predict
    replace = Path.replace

    def interrupt(path, destination):
        if path.suffix == ".sha256":
            raise OSError("interrupted")
        return replace(path, destination)

    with monkeypatch.context() as patch:
        patch.setattr(Path, "replace", interrupt)
        with pytest.raises(OSError, match="interrupted"):
            run()
    assert not run()[1]["cached"]
    assert run()[1]["cached"]
    assert calls == ["s42", "s42"]
