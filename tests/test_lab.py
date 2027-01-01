import numpy as np
import soundfile as sf

from lab.audio import SR, convert, crop, from_midi, midi, note, synth
from lab.metrics import match, score
from lab.suite import fixture


def test_chord_octave_and_repeats():
    ref = [note(p, 0, 0.2) for p in (60, 64, 67)] + [note(60, 0.21, 0.5)]
    pred = ref[:2] + [note(79, 0, 0.21), note(60, 0.25, 0.9)]
    r = score(ref, pred)
    assert r["f1"] == 0.75 and r["octave_errors"] == r["phantom"] == r["missed"] == 1
    assert r["chords"]["rate"] == 0 and r["repeats"]["rate"] == 1
    assert r["onsets_ms"]["25"]["hits"] == 2 and r["offset_f1"] == 0.5
    assert score(ref, ref)["chords"]["rate"] == 1


def test_matching_and_empty():
    assert match(
        [note(60, 0, 0.1), note(60, 0.05, 0.1)],
        [note(60, 0.04, 0.1), note(60, 0.09, 0.1)],
    ) == {0: 0, 1: 1}
    assert score([], [])["f1"] is None
    assert score([note(60, 1, 2)], [])["recall"] == 0


def test_roundtrip(tmp_path):
    ref, sections, _ = fixture()
    assert {n["pitch"] for n in ref} == set(range(21, 109))
    path = tmp_path / "test.mid"
    midi(ref, path)
    result = score(ref, from_midi(path), sections)
    assert result["offset_f1"] == result["f1"] == 1
    assert crop([note(60, 1, 3)], 2, 2.5) == [note(60, 0, 0.5)]


def test_render_and_convert(tmp_path):
    x = synth([note(60, 0.25, 0.6)], 1)
    assert len(x) == SR
    assert 0.25 <= np.argmax(abs(x) > 0.01) / SR < 0.29
    sf.write(tmp_path / "x.flac", x, SR)
    convert(tmp_path / "x.flac", tmp_path / "out.wav", 0.1, 0.6)
    assert sf.info(tmp_path / "out.wav").frames == SR // 2


def test_unlabelled_disagreements():
    from lab.review import disagreements

    a = [note(60, 0, 0.1), note(48, 5.1, 5.3)]
    b = [note(60, 0.025, 0.3), note(49, 5.1, 5.3)]
    result = disagreements(a, b, 5.4)
    assert result["agreement"] == 0.5
    assert result["windows"][0]["count"] == 2
    assert result["windows"][0]["end"] == 5.4
