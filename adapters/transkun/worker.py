"""Isolated, batch-friendly Transkun V2 worker. All times are clip-relative."""
import hashlib
import json
import math
import resource
import sys
import time
from pathlib import Path

import numpy as np
import torch
from scipy.io import wavfile

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE / "upstream"))
from transkun.ModelTransformer import Config, TransKun  # noqa: E402

ASSETS = json.loads((HERE / "assets.json").read_text())
OPTIONS = json.loads((HERE / "options.json").read_text())


def resolve(user):
    if not isinstance(user, dict):
        raise TypeError("Transkun options must be a JSON object")
    config = OPTIONS["defaults"] | user
    unknown = config.keys() - OPTIONS["defaults"].keys()
    if unknown:
        raise ValueError(f"Unknown Transkun options {unknown}")
    if config["checkpoint"] not in OPTIONS["checkpoints"]:
        raise ValueError(f"Choose from {OPTIONS['checkpoints']}")
    for key in ("hop", "segment", "interval_bias"):
        value = config[key]
        if type(value) not in (int, float) or not math.isfinite(value):
            raise ValueError(f"{key} must be a finite number")
    if not 0.25 <= config["hop"] < config["segment"] <= 32:
        raise ValueError("Expected 0.25 <= hop < segment <= 32 seconds")
    if type(config["merge_incomplete"]) is not bool:
        raise TypeError("merge_incomplete must be a boolean")
    if type(config["threads"]) is not int or not 1 <= config["threads"] <= 32:
        raise ValueError("threads must be an integer in [1, 32]")
    return config


def load(config):
    name = config["checkpoint"]
    spec = ASSETS["checkpoints"][name]
    path = HERE / "weights" / f"{name}.pt"
    conf = path.with_suffix(".conf").read_bytes()
    if (hashlib.sha256(path.read_bytes()).hexdigest() != spec["weights"]
            or hashlib.sha256(conf).hexdigest() != spec["conf"]):
        raise ValueError("Checkpoint checksum mismatch. Run adapters/transkun/setup.sh")
    cfg = Config()
    vars(cfg).update(json.loads(conf)["Model"]["config"])
    model = TransKun(conf=cfg)
    checkpoint = torch.load(path, map_location="cpu", weights_only=True)
    key = "best_state_dict" if "best_state_dict" in checkpoint else "state_dict"
    model.load_state_dict(checkpoint[key], strict=True)
    model.eval()

    # The last dimension is [-64 (sustain), -67 (soft), 21, ..., 108].
    # Bias only note interval scores before semi-CRF decoding, leaving skips alone.
    if config["interval_bias"]:
        def shift_note_scores(_module, _inputs, outputs):
            scores, _ = outputs
            if scores.shape[-1] != 90:
                raise RuntimeError(f"Unexpected score shape {scores.shape}")
            scores[..., 2:].add_(config["interval_bias"])
        model.scorer.register_forward_hook(shift_note_scores)
    return model, key


@torch.inference_mode()
def run(request):
    config = resolve(request.get("config", {}))
    torch.set_num_threads(config["threads"])
    torch.manual_seed(0)
    model, key = load(config)
    for job in request["jobs"]:
        rate, samples = wavfile.read(job["audio"])
        if rate != model.fs or samples.ndim != 1 or samples.dtype != np.int16 or not len(samples):
            raise ValueError(f"Expected nonempty mono PCM16 WAV at {model.fs} Hz")
        x = torch.from_numpy(samples.astype(np.float32)[:, None] / 32768)
        started = time.perf_counter()
        events = model.transcribe(x, stepInSecond=config["hop"],
                                  segmentSizeInSecond=config["segment"],
                                  mergeIncompleteEvent=config["merge_incomplete"])
        elapsed = time.perf_counter() - started
        raw = [dict(pitch=int(e.pitch), start=float(e.start), end=float(e.end),
                    velocity=int(e.velocity), has_onset=bool(e.hasOnset),
                    has_offset=bool(e.hasOffset)) for e in events]
        duration = len(samples) / rate
        notes = [
            dict(pitch=e["pitch"], start=e["start"], end=min(duration, e["end"]),
                 velocity=max(1, e["velocity"]))
            for e in raw if e["pitch"] > 0 and e["start"] < min(e["end"], duration)
        ]
        notes.sort(key=lambda e: (e["start"], e["pitch"]))
        result = {
            "notes": notes, "raw_events": raw, "seconds": elapsed,
            "version": f"Transkun V2 {ASSETS['commit']}",
            "config": config, "device": "cpu", "torch": torch.__version__,
            "checkpoint": ASSETS["checkpoints"][config["checkpoint"]], "state_key": key,
            "peak_rss_bytes": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss
                              * (1 if sys.platform == "darwin" else 1024),
        }
        output = Path(job["output"])
        temp = output.with_suffix(".tmp")
        temp.write_text(json.dumps(result, allow_nan=False))
        temp.replace(output)
        print(f"Transkun {config['checkpoint']}: {len(notes)} notes in {elapsed:.2f}s", flush=True)


if __name__ == "__main__":
    run(json.loads(Path(sys.argv[1]).read_text()))
