import numpy as np
import pytest
import soundfile as sf

from lab.audio import SR, match_level
from lab.listening import write_listening_copy


@pytest.mark.parametrize("frames", [10, SR, SR + 1, 2 * SR, 5 * SR + SR // 20 + 2])
@pytest.mark.parametrize("kind", ["silence", "impulse", "dynamic"])
def test_listening_copy_matches_full_recording(tmp_path, kind, frames):
    source = tmp_path / "input.wav"
    expected = tmp_path / "reference.wav"
    output = tmp_path / "original.wav"
    x = np.zeros(frames)
    if kind == "dynamic":
        x = np.random.default_rng(24).uniform(-0.5, 0.5, frames)
        x[: frames // 2] *= 0.01
    if kind == "impulse":
        x[SR - 1 : SR + 2] = -1.0
        x[-1] = 0.8
    sf.write(source, x, SR)
    before = source.read_bytes()
    canonical, _ = sf.read(source)
    sf.write(expected, match_level(canonical, -24), SR)
    assert write_listening_copy(source, output) == frames / SR
    assert source.read_bytes() == before
    assert output.read_bytes() == expected.read_bytes()
