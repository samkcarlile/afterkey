import json
import math
import shutil
import subprocess
import tempfile
import time
import uuid
from pathlib import Path
from typing import Literal

from fastapi import FastAPI, Header, HTTPException, UploadFile
from fastapi.responses import FileResponse, JSONResponse
from pydantic import BaseModel, Field, TypeAdapter
from starlette.middleware.trustedhost import TrustedHostMiddleware

from . import core
from .audio import crop, midi
from .core import DATA, load, models, prepare, save
from .jobs import JobQueue

app = FastAPI()
app.add_middleware(
    TrustedHostMiddleware, allowed_hosts=["localhost", "127.0.0.1", "testserver"]
)
jobs = JobQueue()


@app.middleware("http")
async def local(request, call_next):
    if request.headers.get("sec-fetch-site") == "cross-site" or request.headers.get(
        "origin", "http://127.0.0.1"
    ).split("://")[-1].split(":")[0] not in ("localhost", "127.0.0.1"):
        return JSONResponse({"detail": "Local use only"}, 403)
    return await call_next(request)


def checked(folder, ident, marker):
    if not ident.isalnum() or not (folder / ident / marker).is_file():
        raise HTTPException(404, "Unknown ID")
    return folder / ident


def directory(ident):
    return checked(DATA / "clips", ident, "clip.json")


class Clip(BaseModel, strict=True, allow_inf_nan=False):
    id: str
    kind: Literal["real", "synthetic"]
    name: str
    duration: float = Field(gt=0, lt=2**63)
    start: float = Field(ge=0)
    full_recording: bool = False


def read_clip(root):
    try:
        data = load(root / "clip.json")
        clip = Clip.model_validate(data)
        if clip.id == root.name and clip.id.isalnum():
            json.dumps(data, allow_nan=False)
            return data
    except (OSError, ValueError):
        pass
    raise HTTPException(409, "Recording manifest unavailable")


def newest(folder, pattern):
    entries = []
    for path in folder.glob(pattern):
        try:
            entries.append((path.stat().st_mtime_ns, path.parent))
        except OSError:
            continue
    return sorted(entries, reverse=True)


def recordings():
    for modified, root in newest(DATA / "clips", "*/clip.json"):
        try:
            yield modified, read_clip(root)
        except HTTPException:
            continue


def collection_id():
    DATA.mkdir(parents=True, exist_ok=True)
    marker = DATA / "collection_id"
    if not marker.exists():
        # Publish a complete ID once, even on simultaneous first connections.
        with tempfile.NamedTemporaryFile(dir=DATA, mode="w") as f:
            f.write(uuid.uuid4().hex + "\n")
            f.flush()
            try:
                marker.hardlink_to(f.name)
            except FileExistsError:
                pass
    return uuid.UUID(marker.read_text().strip()).hex


@app.get("/api/health")
def health():
    try:
        ident = collection_id()
    except (OSError, ValueError):
        raise HTTPException(503, "Collection unavailable")
    return {
        "service": "keyframe",
        "api_major": 1,
        "collection_id": ident,
        "ready": True,
    }


def basename(name):
    return Path((name or "").replace("\\", "/")).name or "Recording"


def touch(clip):
    save(directory(clip["id"]) / "last_used.json", time.time())


def full_recording(clip):
    if "full_recording" in clip:
        return clip["full_recording"]
    try:
        duration = float(clip["metadata"]["format"]["duration"])
    except (KeyError, TypeError, ValueError, OverflowError):
        return False
    # Allow for encoder delay and container duration rounding on older imports.
    return clip["start"] == 0 and abs(clip["duration"] - duration) <= 0.05


@app.get("/api/recents")
def recents():
    rows = []
    for modified, clip in recordings():
        if clip["kind"] != "real" or not full_recording(clip):
            continue
        try:
            last = float(load(DATA / "clips" / clip["id"] / "last_used.json"))
            if not math.isfinite(last):
                raise ValueError
        except (OSError, ValueError, TypeError, OverflowError):
            last = modified / 1e9
        rows.append((last, clip))

    summaries = []
    available = models()
    for last, clip in sorted(rows, key=lambda row: -row[0])[:10]:
        results = {}
        for model in available:
            try:
                key = core.current_key(clip, core.inference_key(clip, model, {}))
            except OSError:
                continue
            result = core.midi_result(clip, key)
            if result:
                results[model] = {
                    "id": key,
                    "note_count": len(result["notes"]),
                    "audio_available": core.rendered(clip, key, result),
                }
        summaries.append(
            {
                "id": clip["id"],
                "name": basename(clip["name"]),
                "duration": clip["duration"],
                "last_used": last,
                "results": results,
            }
        )
    return summaries


@app.get("/api/models")
def options():
    return models()


@app.get("/api/clips")
def collection():
    return [clip for _, clip in recordings()]


@app.post("/api/clips")
def upload(file: UploadFile):
    DATA.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=DATA) as f:
        shutil.copyfileobj(file.file, f)
        f.flush()
        try:
            clip = prepare(f.name, name=basename(file.filename))
            Clip.model_validate(clip)
            touch(clip)
            return clip
        except (
            subprocess.CalledProcessError,
            ValueError,
            KeyError,
            TypeError,
            AttributeError,
        ):
            raise HTTPException(422, "Unable to decode audio")


class Annotation(BaseModel, strict=True, allow_inf_nan=False, extra="forbid"):
    pitch: int = Field(ge=21, le=108)
    start: float = Field(ge=0)
    end: float = Field(gt=0)
    text: str
    model: str
    kind: Literal["missing", "incorrect"]


flags = TypeAdapter(list[Annotation])


def annotation_state(items):
    data = [item.model_dump() for item in items]
    return {"annotations": data, "annotation_revision": core.digest(data)}


def read_annotations(root):
    try:
        items = flags.validate_python(load(root / "annotations.json"))
        if all(item.end > item.start for item in items):
            return annotation_state(items)
    except FileNotFoundError:
        if not (root / "annotations.json").is_symlink():
            return annotation_state([])
    except (ValueError, OSError):
        pass
    return {"annotations": [], "annotation_revision": None}


@app.get("/api/clips/{ident}")
def detail(ident: str):
    root = directory(ident)
    clip = read_clip(root)
    results = []
    for _, folder in newest(root, "results/*/result.json"):
        key = folder.name
        if key.isalnum() and (result := core.midi_result(clip, key)):
            results.append(
                result | {"audio_available": core.rendered(clip, key, result)}
            )
    return clip | read_annotations(root) | {"results": results}


@app.put("/api/clips/{ident}/annotations")
def annotate(ident: str, items: list[Annotation], if_match: str | None = Header(None)):
    root = directory(ident)
    read_clip(root)
    if not if_match:
        raise HTTPException(428, "Load flags before editing")
    if any(item.end <= item.start for item in items):
        raise HTTPException(422, "Empty annotation")
    with core._lock("annotations-" + ident):
        if if_match != read_annotations(root)["annotation_revision"]:
            raise HTTPException(
                409, "Flags changed or unavailable. Reload before editing."
            )
        state = annotation_state(items)
        save(root / "annotations.json", state["annotations"])
        return state


class Request(BaseModel):
    configs: dict[str, dict]


@app.post("/api/clips/{ident}/run")
def submit(ident: str, request: Request):
    clip = read_clip(directory(ident))
    if not request.configs or set(request.configs) - models().keys():
        raise HTTPException(422, "Select a valid model")
    touch(clip)
    try:
        return {"job": jobs.submit(clip, request.configs)}
    except FileNotFoundError:
        raise HTTPException(409, "Audio missing. Import the recording again.")


@app.get("/api/jobs/{key}")
def progress(key: str):
    state = jobs.get(key)
    if state is None:
        raise HTTPException(404, "Job unavailable")
    return state


@app.get("/api/clips/{ident}/audio/{key}")
def audio(ident: str, key: str):
    root = directory(ident)
    clip = read_clip(root)
    path = (
        root / "original.wav"
        if key == "original"
        else checked(root / "results", key, "result.json") / "piano.wav"
    )
    if not path.is_file() or (
        key != "original" and not core.rendered(clip, key, core.midi_result(clip, key))
    ):
        raise HTTPException(404, "Audio unavailable")
    return FileResponse(path, media_type="audio/wav")


@app.get("/api/clips/{ident}/midi/{key}")
def export(ident: str, key: str, start: float = 0, end: float | None = None):
    root = directory(ident)
    result = checked(root / "results", key, "result.json")
    clip = read_clip(root)
    data = core.midi_result(clip, key)
    if not data:
        raise HTTPException(404, "MIDI unavailable")
    path = result / "notes.mid"
    if start or end is not None:
        end = end if end is not None else clip["duration"]
        if not 0 <= start < end <= clip["duration"] + 0.01:
            raise HTTPException(422, "Invalid range")
        path = result / f"{start}-{end}.mid"
        with core.atomic(path) as tmp:
            midi(crop(data["notes"], start, end), tmp)
    if not path.is_file():
        raise HTTPException(404, "MIDI unavailable")
    return FileResponse(
        path, filename=f"{data['model']}-{path.name}", media_type="audio/midi"
    )
