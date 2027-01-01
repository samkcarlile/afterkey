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
CACHE = Path(os.environ.get("AFTERKEY_CACHE", HERE / ".cache"))
CACHE.mkdir(parents=True, exist_ok=True)
os.environ["JAX_PLATFORMS"] = "cpu"
os.environ["MPLCONFIGDIR"] = str(CACHE / "mpl")
os.environ["XDG_CACHE_HOME"] = str(CACHE)
os.environ["MPLBACKEND"] = "Agg"
sys.path.insert(0, str(HERE / "upstream"))

import labels
import numpy as np
from eval_metrics import decode_packed_with_backend

# isort: split
import probabilities
from probabilities import ASSETS, MEMBERS, frames

if "AFTERKEY_MODEL_DIRECTORY" in os.environ:
    probabilities.CACHE = CACHE
    probabilities.WEIGHTS = Path(os.environ["AFTERKEY_MODEL_DIRECTORY"]) / probabilities.WEIGHTS.name

VERSION = f"{ASSETS['version']} EMA step 150000 / {ASSETS['commit']}"


def resolve(config):
    if not isinstance(config, dict):
        raise TypeError("Kasper settings must be a JSON object")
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


def process(job, models, config, decoder, revision):
    start = time.perf_counter()
    arrays, members = frames(
        job["audio"], models, config["checkpoint"], config["overlap"], revision
    )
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
        "archive_sha256": ASSETS["archive"],
        "inference_revision": revision,
        "seconds": time.perf_counter() - start,
    }
    target = Path(job["output"])
    with NamedTemporaryFile(mode="w", dir=target.parent, delete=False) as tmp:
        json.dump(result, tmp, allow_nan=False)
    os.replace(tmp.name, target)


if __name__ == "__main__":
    request = json.loads(Path(sys.argv[1]).read_text())
    config, decoder = resolve(request["config"])
    revision = request["inference_revision"]
    if not isinstance(revision, str) or not revision:
        raise ValueError("Missing inference revision")
    models = {}
    for job in request["jobs"]:
        process(job, models, config, decoder, revision)
