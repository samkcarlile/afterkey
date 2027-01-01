import shutil
import subprocess
import tempfile
import uuid
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from typing import Literal

from fastapi import FastAPI, HTTPException, UploadFile
from fastapi.responses import FileResponse, JSONResponse
from pydantic import BaseModel, Field
from starlette.middleware.trustedhost import TrustedHostMiddleware

from .audio import crop, midi
from .core import DATA, load, models, prepare, run, save

app = FastAPI()
app.add_middleware(
    TrustedHostMiddleware, allowed_hosts=["localhost", "127.0.0.1", "testserver"]
)
pool = ThreadPoolExecutor(max_workers=1)
jobs = {}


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


@app.get("/api/models")
def options():
    return models()


@app.get("/api/clips")
def collection():
    return newest(DATA / "clips", "*/clip.json")


@app.post("/api/clips")
def upload(file: UploadFile):
    DATA.mkdir(exist_ok=True)
    with tempfile.NamedTemporaryFile(dir=DATA) as f:
        shutil.copyfileobj(file.file, f)
        f.flush()
        try:
            return prepare(f.name, name=Path(file.filename or "Recording").name)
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
    key = uuid.uuid4().hex

    def update(message, status="running"):
        jobs[key] = {"status": status, "message": message}

    def process():
        try:
            for model, config in request.configs.items():
                run([clip], model, config, progress=update)
            update("Ready", "done")
        except Exception as e:  # noqa: BLE001 - propagate worker errors into job status
            update(str(e), "error")

    update("Queued")
    pool.submit(process)
    return {"job": key}


@app.get("/api/jobs/{key}")
def progress(key: str):
    if key not in jobs:
        raise HTTPException(404, "Job unavailable")
    return jobs[key]


@app.get("/api/clips/{ident}/audio/{key}")
def audio(ident: str, key: str):
    root = directory(ident)
    return FileResponse(
        root / "original.wav"
        if key == "original"
        else checked(root / "results", key, "result.json") / "piano.wav",
        media_type="audio/wav",
    )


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
        midi(crop(data["notes"], start, end), path)
    return FileResponse(
        path, filename=f"{data['model']}-{path.name}", media_type="audio/midi"
    )
