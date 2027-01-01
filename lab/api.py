import shutil
import subprocess
import tempfile
import time
from pathlib import Path

from fastapi import FastAPI, Header, HTTPException, UploadFile
from fastapi.responses import FileResponse, JSONResponse
from pydantic import BaseModel, Field
from starlette.middleware.trustedhost import TrustedHostMiddleware

from . import annotations, results, store
from .audio import crop, midi
from .jobs import JobQueue
from .locations import CACHES, PACKAGED, cache_root
from .recent import recent_recordings
from .recordings import Clip, prepare, read_manifest, recordings
from .store import atomic, save
from .workers import WorkerError, models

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
    return checked(store.DATA / "clips", ident, "clip.json")


def read_clip(root):
    try:
        return read_manifest(root)
    except ValueError as exc:
        raise HTTPException(409, str(exc)) from exc


@app.get("/api/health")
def health():
    try:
        ident = store.collection_id()
    except (OSError, ValueError):
        raise HTTPException(503, "Collection unavailable")
    return {
        "service": "afterkey",
        "api_major": 1,
        "collection_id": ident,
        "ready": True,
        **({"standalone": True} if PACKAGED else {}),
    }


def basename(name):
    return Path((name or "").replace("\\", "/")).name or "Recording"


def touch(clip):
    save(directory(clip["id"]) / "last_used.json", time.time())


@app.get("/api/recents")
def recents():
    summaries = []
    for last, clip in recent_recordings():
        summary = {
            r["model"]: {
                "id": r["id"],
                "note_count": r["note_count"],
                "audio_available": r["audio_available"],
                "current_default": r["current_default"],
            }
            for r in results.history(clip, summaries=True)
        }
        summaries.append(
            {
                "id": clip["id"],
                "name": basename(clip["name"]),
                "duration": clip["duration"],
                "last_used": last,
                "results": summary,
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
    store.DATA.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=store.DATA) as f:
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


@app.get("/api/clips/{ident}")
def detail(ident: str):
    root = directory(ident)
    clip = read_clip(root)
    return clip | annotations.read(root) | {"results": results.history(clip)}


@app.post("/api/clips/{ident}/render/{key}")
def repair(ident: str, key: str):
    root = directory(ident)
    checked(root / "results", key, "result.json")
    clip = read_clip(root)
    try:
        result = results.repair_render(clip, key)
    except Exception as exc:
        raise HTTPException(503, "Unable to render listening audio") from exc
    if not result:
        raise HTTPException(404, "Unknown result")
    return {"id": key}


@app.put("/api/clips/{ident}/annotations")
def annotate(
    ident: str, items: list[annotations.Annotation], if_match: str | None = Header(None)
):
    root = directory(ident)
    read_clip(root)
    if not if_match:
        raise HTTPException(428, "Load flags before editing")
    try:
        return annotations.replace(root, items, if_match)
    except annotations.InvalidAnnotation as exc:
        raise HTTPException(422, str(exc)) from exc
    except annotations.Conflict as exc:
        raise HTTPException(409, str(exc)) from exc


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
    except WorkerError as exc:
        raise HTTPException(409, str(exc)) from exc
    except FileNotFoundError:
        raise HTTPException(409, "Audio or adapter missing. Check Diagnostics.")
    except ValueError as exc:
        raise HTTPException(422, "Invalid model settings") from exc


class KasperBatch(BaseModel):
    clips: list[str] = Field(min_length=1, max_length=3)


@app.post("/api/kasper-batch")
def submit_kasper(request: KasperBatch):
    clips = [read_clip(directory(ident)) for ident in request.clips]
    if "kasper" not in models():
        raise HTTPException(422, "Select a valid model")
    for clip in clips:
        touch(clip)
    try:
        return {"jobs": jobs.submit_kasper(clips)}
    except WorkerError as exc:
        raise HTTPException(409, str(exc)) from exc
    except FileNotFoundError:
        raise HTTPException(409, "Audio or adapter missing. Check Diagnostics.")
    except ValueError as exc:
        raise HTTPException(422, "Invalid model settings") from exc


@app.get("/api/jobs/{key}")
def progress(key: str):
    state = jobs.get(key)
    if state is None:
        raise HTTPException(404, "Job unavailable")
    return state


@app.get("/api/clips/{ident}/results/{key}")
def selected_result(
    ident: str, key: str, x_afterkey_playback: str | None = Header(None)
):
    root = directory(ident)
    checked(root / "results", key, "result.json")
    clip = read_clip(root)
    local = x_afterkey_playback == "local"
    result = results.ready_result(clip, key) if local else results.published(clip, key)
    if not result:
        raise HTTPException(404, "Result unavailable")
    response = {field: result[field] for field in ("id", "clip", "model", "notes")}
    if local:
        # Only advertise a storage class, never a filesystem path. Older APIs
        # omit this field and clients can still use the download endpoints.
        if not (root / "original.wav").is_file():
            raise HTTPException(404, "Audio unavailable")
        if (
            results.render_path(clip, key, result)
            == root / "results" / key / "piano.wav"
        ):
            response["audio_store"] = "legacy"
        else:
            response["audio_store"] = (
                "system" if cache_root(store.DATA) == CACHES else "collection"
            )
    return response


@app.get("/api/clips/{ident}/audio/{key}")
def audio(ident: str, key: str):
    root = directory(ident)
    clip = read_clip(root)
    path = root / "original.wav"
    if key != "original":
        checked(root / "results", key, "result.json")
        path = results.render_path(clip, key)
    if not path.is_file() or (
        key != "original"
        and not results.rendered(clip, key, results.midi_result(clip, key))
    ):
        raise HTTPException(404, "Audio unavailable")
    return FileResponse(path, media_type="audio/wav")


@app.get("/api/clips/{ident}/midi/{key}")
def export(ident: str, key: str, start: float = 0, end: float | None = None):
    root = directory(ident)
    result = checked(root / "results", key, "result.json")
    clip = read_clip(root)
    data = results.midi_result(clip, key)
    if not data:
        raise HTTPException(404, "MIDI unavailable")
    path = result / "notes.mid"
    if start or end is not None:
        end = end if end is not None else clip["duration"]
        if not 0 <= start < end <= clip["duration"] + 0.01:
            raise HTTPException(422, "Invalid range")
        path = result / f"{start}-{end}.mid"
        with atomic(path) as tmp:
            midi(crop(data["notes"], start, end), tmp)
    if not path.is_file():
        raise HTTPException(404, "MIDI unavailable")
    return FileResponse(
        path, filename=f"{data['model']}-{path.name}", media_type="audio/midi"
    )
