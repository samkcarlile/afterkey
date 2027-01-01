import shutil
import subprocess
import tempfile
import time
import uuid
from pathlib import Path
from typing import Literal

from fastapi import FastAPI, HTTPException, UploadFile
from fastapi.responses import FileResponse, JSONResponse
from pydantic import BaseModel, Field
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


def newest(folder, pattern):
    return [
        load(p)
        for p in sorted(folder.glob(pattern), key=lambda p: -p.stat().st_mtime_ns)
    ]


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
    except (KeyError, TypeError, ValueError):
        return False
    # Allow for encoder delay and container duration rounding on older imports.
    return clip["start"] == 0 and abs(clip["duration"] - duration) <= 0.05


@app.get("/api/recents")
def recents():
    rows = []
    for path in (DATA / "clips").glob("*/clip.json"):
        clip = load(path)
        if clip["kind"] != "real" or not full_recording(clip):
            continue
        used = path.with_name("last_used.json")
        last = load(used) if used.exists() else path.stat().st_mtime
        rows.append((last, clip))

    summaries = []
    available = models()
    for last, clip in sorted(rows, key=lambda row: -row[0])[:10]:
        results = {}
        for model in available:
            try:
                key = core.inference_key(clip, model, {})
            except FileNotFoundError:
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
    return newest(DATA / "clips", "*/clip.json")


@app.post("/api/clips")
def upload(file: UploadFile):
    DATA.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=DATA) as f:
        shutil.copyfileobj(file.file, f)
        f.flush()
        try:
            clip = prepare(f.name, name=basename(file.filename))
            touch(clip)
            return clip
        except (subprocess.CalledProcessError, ValueError):
            raise HTTPException(422, "Unable to decode audio")


@app.get("/api/clips/{ident}")
def detail(ident: str):
    root = directory(ident)
    path = root / "annotations.json"
    return dict(
        **load(root / "clip.json"),
        annotations=load(path) if path.exists() else [],
        results=newest(root, "results/*/result.json"),
    )


class Annotation(BaseModel):
    pitch: int = Field(ge=21, le=108)
    start: float = Field(ge=0)
    end: float = Field(gt=0)
    text: str
    model: str
    kind: Literal["missing", "incorrect"]


@app.put("/api/clips/{ident}/annotations")
def annotate(ident: str, items: list[Annotation]):
    root = directory(ident)
    if any(item.end <= item.start for item in items):
        raise HTTPException(422, "Empty annotation")
    save(root / "annotations.json", [item.model_dump() for item in items])
    return items


class Request(BaseModel):
    configs: dict[str, dict]


@app.post("/api/clips/{ident}/run")
def submit(ident: str, request: Request):
    clip = load(directory(ident) / "clip.json")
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
    path = (
        root / "original.wav"
        if key == "original"
        else checked(root / "results", key, "result.json") / "piano.wav"
    )
    if not path.is_file() or (
        key != "original"
        and load(path.with_name("result.json")).get("renderer", True) is None
    ):
        raise HTTPException(404, "Audio unavailable")
    return FileResponse(path, media_type="audio/wav")


@app.get("/api/clips/{ident}/midi/{key}")
def export(ident: str, key: str, start: float = 0, end: float | None = None):
    root = directory(ident)
    result = checked(root / "results", key, "result.json")
    data = load(result / "result.json")
    path = result / "notes.mid"
    if start or end is not None:
        end = end if end is not None else load(root / "clip.json")["duration"]
        if not 0 <= start < end <= load(root / "clip.json")["duration"] + 0.01:
            raise HTTPException(422, "Invalid range")
        path = result / f"{start}-{end}.mid"
        with core.atomic(path) as tmp:
            midi(crop(data["notes"], start, end), tmp)
    if not path.is_file():
        raise HTTPException(404, "MIDI unavailable")
    return FileResponse(
        path, filename=f"{data['model']}-{path.name}", media_type="audio/midi"
    )
