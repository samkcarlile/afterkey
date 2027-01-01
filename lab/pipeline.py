"""One shared worker reservation covers cache lookup, inference and publication."""

from . import store, workers
from .locations import cache_root
from .results import current_key, publish, published, read_predictions
from .store import digest, load, lock, save
from .workers import inference_key, worker


def valid_output(raw):
    return (
        isinstance(raw, dict)
        and isinstance(raw.get("version"), str)
        and bool(raw["version"].strip())
        and isinstance(raw.get("config"), dict)
        and type(raw.get("seconds")) in (float, int)
        and raw["seconds"] >= 0
        and not {
            "id",
            "clip",
            "requested",
            "renderer",
            "cached",
            "fingerprint",
            "stages",
            "raw_digest",
        }.intersection(raw)
    )


def _cached(key):
    folder = cache_root(store.DATA) / key
    try:
        profile = load(folder / "profile.json")
        raw = read_predictions(folder / "raw.json")
        if (
            isinstance(profile, dict)
            and profile.get("cache_key") == key
            and raw
            and profile.get("raw_digest") == digest(raw)
            and valid_output(raw)
        ):
            return profile | raw
    except (OSError, ValueError):
        pass
    return None


def run(
    clips,
    model,
    config=None,
    refresh=False,
    progress=print,
    *,
    isolate_publication=False,
):
    """Queued jobs can opt into per-document errors once inference succeeds."""
    with lock("worker"):
        return _run(clips, model, config or {}, refresh, progress, isolate_publication)


def _run(clips, model, config, refresh, progress, isolate_publication):
    fingerprint = workers.fingerprint_model(model, config)
    jobs = {}
    outputs = []
    predictions = {}
    for clip in clips:
        key = inference_key(clip, model, config, fingerprint=fingerprint)
        # Only unpublished work is shared. Two documents for identical PCM
        # may have been independently refreshed.
        saved = None if refresh else published(clip, current_key(clip, key))
        outputs.append((clip, key, saved))
        if saved or key in predictions or key in jobs:
            continue
        if not refresh and (cached := _cached(key)):
            predictions[key] = cached
        else:
            audio = store.DATA / "clips" / clip["id"] / "input.wav"
            pending = cache_root(store.DATA) / key / "pending"
            pending.mkdir(parents=True, exist_ok=True)
            (pending / "raw.json").unlink(missing_ok=True)
            jobs[key] = (audio, pending)
    if jobs:
        progress(f"{model} · processing {len(jobs)} clip(s)")
        profile = worker(model, list(jobs.values()), config, progress)
        for key, (_, pending) in jobs.items():
            path = pending / "raw.json"
            raw = read_predictions(path)
            if not valid_output(raw):
                raise workers.WorkerError(
                    f"Invalid {model} output. Check adapter compatibility."
                )
            metadata = profile | {"raw_digest": digest(raw), "cache_key": key}
            predictions[key] = metadata | raw
            path.replace(pending.parent / "raw.json")
            save(pending.parent / "profile.json", metadata)
    results = []
    for clip, key, saved in outputs:
        result = dict(
            saved or predictions[key],
            id=key,
            model=model,
            clip=clip["id"],
            requested=config,
            fingerprint=fingerprint,
            cached=saved is not None or key not in jobs,
        )
        progress(f"{model} · rendering {clip['name']}")
        try:
            publish(clip, result, refresh)
        except Exception as exc:
            if not isolate_publication:
                raise
            results.append(exc)
        else:
            results.append(result)
    return results
