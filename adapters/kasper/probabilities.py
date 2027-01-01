"""Kasper preprocessing and stitched member probabilities, independent of decoding."""

import hashlib
import json
import os
from pathlib import Path
from tempfile import TemporaryDirectory

import numpy as np

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache"
ASSETS = json.loads((HERE / "assets.json").read_text())
WEIGHTS = HERE / f"weights/audio_to_midi_checkpoints_{ASSETS['version']}_ensemble"
MEMBERS = {"ensemble": ["s42", "s137"], "s42": ["s42"], "s137": ["s137"]}


def load_models():
    import infer

    infer.configure_jax_eval_cache(CACHE / "jit")
    model, state = infer.load_checkpoint_for_inference(WEIGHTS, ensemble_mode="all")
    if len(model.members) != 2 or len(state.states) != 2:
        raise ValueError("Expected both ensemble members")
    return dict(zip(MEMBERS["ensemble"], zip(model.members, state.states)))


def predict(models, samples, member, overlap):
    import infer

    if not models:
        models.update(load_models())
    windows, duration = infer.slice_audio_windows(samples, 16000, overlap=overlap)
    _, probs, dpf = infer.predict_and_stitch(
        *models[member],
        windows,
        duration,
        overlap=overlap,
        valid_samples=samples.shape[1],
        sample_rate=16000,
        batch_size=1,
        include_finger_release=True,
        verbose=False,
    )
    if dpf != 0.02:
        raise ValueError(f"Unexpected predictions for {member}")
    return probs


def valid(probs, frames):
    return (
        isinstance(probs, np.ndarray)
        and probs.dtype == np.float32
        and probs.shape == (frames, 531)
        and probs.flags.c_contiguous
        and np.isfinite(probs).all()
        and probs.min() >= 0
        and probs.max() <= 1
    )


def _checksum(stream, key):
    # Cover both the NPY header and data. Bind the bytes to the requested cache key.
    return key + " " + hashlib.file_digest(stream, "sha256").hexdigest()


def _read(path, frames):
    try:
        checksum = path.with_suffix(".sha256").read_text()
        with path.open("rb") as stream:
            if checksum != _checksum(stream, path.stem):
                return None
            stream.seek(0)
            probs = np.load(stream, allow_pickle=False)
            if valid(probs, frames):
                return probs
    except (OSError, ValueError, EOFError):
        pass
    return None


def _publish(path, probs):
    # Publish checksum last. Interrupted or mismatched pairs are cache misses.
    with TemporaryDirectory(dir=path.parent) as directory:
        staged = Path(directory) / path.name
        np.save(staged, probs, allow_pickle=False)
        checksum = staged.with_suffix(".sha256")
        with staged.open("rb") as stream:
            checksum.write_text(_checksum(stream, path.stem))
        staged.replace(path)
        checksum.replace(path.with_suffix(".sha256"))


def member_frames(models, samples, member, overlap, revision):
    audio_digest = hashlib.sha256(samples).hexdigest()
    key = hashlib.sha256(
        f"{revision}/{member}/{overlap}/{audio_digest}".encode()
    ).hexdigest()
    folder = Path(os.environ.get("KEYFRAME_PROBABILITIES", CACHE))
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / f"{key}.npy"
    # Upstream rounds 16 kHz input to the nearest 320-sample frame, ties up.
    expected = max(1, (samples.shape[1] + 160) // 320)
    probs = _read(path, expected)
    hit = probs is not None
    if not hit:
        probs = predict(models, samples, member, overlap)
        if not valid(probs, expected):
            raise ValueError(f"Unexpected frame probabilities for {member}")
        _publish(path, probs)
    return probs, {
        "member": member,
        "raw": str(path),
        "cached": hit,
        "sha256": hashlib.sha256(probs).hexdigest(),
    }


def frames(audio, models, checkpoint, overlap, revision):
    import modelutil

    samples = modelutil.load_full_audio(audio, 16000)
    arrays, members = [], []
    for member in MEMBERS[checkpoint]:
        probs, entry = member_frames(models, samples, member, overlap, revision)
        arrays.append(probs)
        members.append(entry)
    return arrays, members
