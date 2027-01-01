"""Batch interface to audio-to-midi. Keep the JAX dependency tree private."""

import hashlib
import json
import os
import sys
import time
from dataclasses import asdict
from pathlib import Path
from tempfile import NamedTemporaryFile

HERE = Path(__file__).resolve().parent
CACHE = HERE / ".cache"
CACHE.mkdir(exist_ok=True)
os.environ["JAX_PLATFORMS"] = "cpu"
os.environ["MPLCONFIGDIR"] = str(CACHE / "mpl")
os.environ["XDG_CACHE_HOME"] = str(CACHE)
os.environ["MPLBACKEND"] = "Agg"
sys.path.insert(0, str(HERE / "upstream"))

import labels
import modelutil
import numpy as np
from eval_metrics import decode_packed_with_backend

VERSION = "v0.7.0 EMA step 150000 / c0c014d4bdaf9e30be8c53671386aefab2c9cb92"
ARCHIVE = "468440f73177ef643b9bce3a7626e564854de776caf06bd1e33c89333ef7c7a0"
WEIGHTS = HERE / "weights/audio_to_midi_checkpoints_v0.7.0_ensemble"
MEMBERS = {"ensemble": ["s42", "s137"], "s42": ["s42"], "s137": ["s137"]}


def resolve(config):
    options = dict(config)
    checkpoint = options.pop("checkpoint", "ensemble")
    overlap = options.pop("overlap", 0.5)
    finger = options.pop("finger_release", False)
    if checkpoint not in MEMBERS or type(finger) is not bool:
        raise ValueError(
            "Expected checkpoint=ensemble/s42/s137 and boolean finger_release"
        )
    if (
        type(overlap) not in (int, float)
        or not 0 <= overlap < 5
        or abs(overlap * 50 - round(overlap * 50)) > 1e-6
    ):
        raise ValueError("Use 0–4.98 s overlap in 20 ms increments")
    backend = options.pop("decoder", "rust")
    if backend not in {"rust", "python"}:
        raise ValueError("Expected decoder=rust/python")
    preset = labels.FINGER_RELEASE_DECODE_CONFIG if finger else labels.DecodeConfig()
    decoder = labels.DecodeConfig(**(asdict(preset) | options))
    labels.validate_decode_config(decoder)
    return dict(
        checkpoint=checkpoint,
        overlap=float(overlap),
        finger_release=finger,
        decoder=backend,
        **asdict(decoder),
    ), decoder


def load_models():
    import infer

    infer.configure_jax_eval_cache(CACHE / "jit")
    model, state = infer.load_checkpoint_for_inference(WEIGHTS, ensemble_mode="all")
    if len(model.members) != 2 or len(state.states) != 2:
        raise ValueError("Expected both members of v0.7.0")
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
    if probs.shape[1] != 531 or dpf != 0.02 or not np.isfinite(probs).all():
        raise ValueError(f"Unexpected predictions for {member}")
    return probs


def process(job, models, config, decoder, revision):
    start = time.perf_counter()
    samples = modelutil.load_full_audio(job["audio"], 16000)
    overlap = config["overlap"]
    audio_digest = hashlib.sha256(samples).hexdigest()
    arrays, members = [], []
    for member in MEMBERS[config["checkpoint"]]:
        key = hashlib.sha256(
            f"{revision}/{member}/{overlap}/{audio_digest}".encode()
        ).hexdigest()
        folder = Path(os.environ.get("KEYFRAME_PROBABILITIES", CACHE))
        folder.mkdir(parents=True, exist_ok=True)
        raw = folder / f"{key}.npy"
        hit = raw.exists()
        if hit:
            probs = np.load(raw)
        else:
            probs = predict(models, samples, member, overlap)
            with NamedTemporaryFile(dir=folder, delete=False) as tmp:
                np.save(tmp, probs)
            os.replace(tmp.name, raw)
        members.append(
            {
                "member": member,
                "raw": str(raw),
                "cached": hit,
                "sha256": hashlib.sha256(probs).hexdigest(),
            }
        )
        arrays.append(probs)

    mean = np.mean(arrays, axis=0)
    if config["finger_release"]:
        packed = labels.build_finger_release_packed_probs(mean)
    else:
        packed = mean[:, : labels.PACKED_HEAD_DIM]
    events = decode_packed_with_backend(
        packed, duration_per_frame=0.02, config=decoder, decoder=config["decoder"]
    )
    notes = [
        {
            "pitch": int(n.midi_key),
            "start": float(n.onset_sec),
            "end": float(n.offset_sec),
            "velocity": int(n.midi_velocity),
        }
        for n in events.notes
    ]
    result = {
        "notes": notes,
        "version": VERSION,
        "config": config,
        "members": members,
        "mean_sha256": hashlib.sha256(mean).hexdigest(),
        "archive_sha256": ARCHIVE,
        "seconds": time.perf_counter() - start,
    }
    target = Path(job["output"])
    with NamedTemporaryFile(mode="w", dir=target.parent, delete=False) as tmp:
        json.dump(result, tmp, allow_nan=False)
    os.replace(tmp.name, target)


if __name__ == "__main__":
    request = json.loads(Path(sys.argv[1]).read_text())
    config, decoder = resolve(request["config"])
    revision = hashlib.sha256(
        Path(__file__).read_bytes() + (HERE / "requirements.txt").read_bytes()
    ).hexdigest()
    models = {}
    for job in request["jobs"]:
        process(job, models, config, decoder, revision)
