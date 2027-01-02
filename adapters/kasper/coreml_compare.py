"""Compare exported Core ML members on complete Kasper runs. See README."""

import argparse
import ctypes
import hashlib
import json
import resource
import sys
from pathlib import Path
from time import perf_counter

from probabilities import valid
from verify import verify
from worker import (
    CACHE,
    MEMBERS,
    VERSION,
    decode_packed_with_backend,
    labels,
    np,
    resolve,
)

sys.path.insert(0, str(CACHE / "coreml"))

import coremltools as ct
import infer
import modelutil

# Core ML's output order differs from the packed Rust ABI.
HEADS = ("onset", "offset", "frame", "velocity", "pedal", "key_offset", "key_frame")


# Python scripts have no AppKit event loop to drain autoreleased objects.
# Copy all outputs before releasing per-prediction Core ML temporaries.
objc = ctypes.CDLL("/usr/lib/libobjc.A.dylib")
objc.objc_autoreleasePoolPush.restype = ctypes.c_void_p
objc.objc_autoreleasePoolPop.argtypes = (ctypes.c_void_p,)
objc.objc_autoreleasePoolPop.restype = None


def packed(model, window):
    pool = objc.objc_autoreleasePoolPush()
    try:
        output = model.predict({"samples": window.astype(np.float16)})
        if output.keys() != set(HEADS):
            raise ValueError("Expected all seven heads")
        return np.concatenate([output[h] for h in HEADS], axis=1)
    finally:
        objc.objc_autoreleasePoolPop(pool)


def predict(model, samples, overlap):
    windows, duration = infer.slice_audio_windows(samples, 16000, overlap=overlap)
    predictions = [packed(model, window) for window in windows]
    stitched, dpf = infer._stitch_window_probs(
        np.asarray(predictions, dtype=np.float32),
        duration,
        overlap,
        valid_samples=samples.shape[1],
        window_samples=windows.shape[-1],
        sample_rate=16000,
    )
    if dpf != 0.02 or not valid(stitched, max(1, (samples.shape[1] + 160) // 320)):
        raise ValueError("Invalid prediction")
    return stitched


def onset_crossings(jax, core, threshold):
    # As in Rust, widen the probabilities before comparing with the f64 cutoff.
    a, b = jax[:, :88].astype(float), core[:, :88].astype(float)
    return [
        {"frame": int(t), "pitch": int(k + 21), "jax": a[t, k], "coreml": b[t, k]}
        for t, k in np.argwhere((a >= threshold) != (b >= threshold))
    ]


def compare(models, audio, baseline):
    config, decoder = resolve({})
    if baseline["config"] != config or baseline["version"] != VERSION:
        raise ValueError("Use a current default Kasper run")
    verify(baseline)
    samples = modelutil.load_full_audio(str(audio), 16000)
    # Reject stale or substituted WAVs using the same cache key as member_frames.
    digest = hashlib.sha256(samples).hexdigest()
    for member in baseline["members"]:
        identity = f"{baseline['inference_revision']}/{member['member']}/{config['overlap']}/{digest}"
        if Path(member["raw"]).stem != hashlib.sha256(identity.encode()).hexdigest():
            raise ValueError("Input no longer matches the JAX run")
    core, jax = [], []
    start = perf_counter()
    for member in baseline["members"]:
        core.append(predict(models[member["member"]], samples, config["overlap"]))
        jax.append(np.load(member["raw"]))
        if core[-1].shape != jax[-1].shape:
            raise ValueError("Frame layout differs from JAX")
    seconds = perf_counter() - start
    if np.array_equal(*core):
        raise ValueError("Identical Core ML members")
    mean = np.mean(core, axis=0)
    reference = np.mean(jax, axis=0)
    delta = np.abs(mean - reference)
    events = decode_packed_with_backend(
        mean[:, : labels.PACKED_HEAD_DIM],
        duration_per_frame=0.02,
        config=decoder,
        decoder=config["decoder"],
    )
    return {
        "coremltools": ct.__version__,
        "seconds": seconds,
        "process_peak_rss_bytes": resource.getrusage(resource.RUSAGE_SELF).ru_maxrss,
        "config": config,
        "baseline_id": baseline["id"],
        "frames": len(mean),
        "mean_sha256": hashlib.sha256(mean).hexdigest(),
        "onset_crossings": onset_crossings(reference, mean, config["onset_threshold"]),
        "member_max_error": {
            name: float(np.max(np.abs(a - b)))
            for name, a, b in zip(models, core, jax, strict=True)
        },
        "max_error": {
            h: float(np.max(cols))
            for h, cols in zip(
                HEADS,
                np.split(delta, [88, 176, 264, 352, 355, 443], axis=1),
                strict=True,
            )
        },
        "notes": [
            {
                "pitch": int(n.midi_key),
                "start": float(n.onset_sec),
                "end": float(n.offset_sec),
                "velocity": int(n.midi_velocity),
            }
            for n in events.notes
        ],
    }


def main(runs, cpu_only):
    plan = ct.ComputeUnit.CPU_ONLY if cpu_only else ct.ComputeUnit.ALL
    start = perf_counter()
    models = {
        name: ct.models.MLModel(str(CACHE / f"{name}.mlpackage"), compute_units=plan)
        for name in MEMBERS["ensemble"]
    }
    print(f"Model load {plan.name}: {perf_counter() - start:.2f}s", flush=True)
    for run in runs:
        lab = run.parent.parent
        out = lab / ("ensemble-cpu" if cpu_only else "ensemble") / run.name
        out.mkdir(parents=True, exist_ok=False)
        for clip in json.loads((run / "report.json").read_text())["cases"]:
            baseline = json.loads((run / clip / "kasper.json").read_text())
            # Resolve relocated checkouts locally, then verify every array digest.
            for member in baseline["members"]:
                member["raw"] = str(
                    lab / "cache/probabilities" / Path(member["raw"]).name
                )
            result = compare(models, lab / "clips" / clip / "input.wav", baseline)
            result["compute"] = plan.name
            case = out / clip
            case.mkdir()
            (case / "coreml.json").write_text(json.dumps(result, allow_nan=False))
            print(
                "Core ML",
                round(result["seconds"], 2),
                "s",
                len(result["notes"]),
                result["max_error"],
                flush=True,
            )


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("runs", type=Path, nargs="+")
    parser.add_argument("--cpu-only", action="store_true")
    args = parser.parse_args()
    main(args.runs, args.cpu_only)
