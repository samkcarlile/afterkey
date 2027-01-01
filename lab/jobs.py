"""One local worker. A job observes one or more shared model tasks."""

import uuid
from concurrent.futures import ThreadPoolExecutor
from dataclasses import dataclass
from threading import Lock

from .pipeline import run
from .results import RenderError, current_key, ready_result
from .workers import WorkerError, inference_key


@dataclass
class Task:
    stage: str = "queued"
    result: str | None = None
    cached: bool = False
    error: str | None = None

    @property
    def running(self):
        return self.stage not in ("done", "error")


def snapshot(tasks):
    def state(stage, message):
        return {
            "status": stage if stage in ("done", "error") else "running",
            "stage": stage,
            "message": message,
            "cached": {m: t.cached for m, t in tasks.items() if t.result},
            "results": {m: t.result for m, t in tasks.items() if t.result},
        }

    for model, task in tasks.items():
        if task.stage in ("processing", "rendering"):
            return state(task.stage, f"{model} · {task.stage}")
    if any(t.running for t in tasks.values()):
        return state("queued", "Queued")
    for model, task in tasks.items():
        if task.stage == "error":
            # Worker exceptions may contain private paths and subprocess logs.
            reason = "rendering failed. MIDI available" if task.result else "failed"
            return state("error", task.error or f"{model} {reason}")
    return state("done", "Ready")


class JobQueue:
    def __init__(self):
        self.pool = ThreadPoolExecutor(max_workers=1)
        self.lock = Lock()
        self.jobs = {}
        self.active = {}
        self.pending = {}

    def get(self, job):
        with self.lock:
            if job in self.jobs:
                return snapshot(self.jobs[job])

    def submit(self, clip, configs):
        keys = {m: inference_key(clip, m, c) for m, c in configs.items()}
        ident = clip["id"]
        request = (ident, frozenset(keys.items()))
        with self.lock:
            if request in self.active:
                return self.active[request]

            tasks = {}
            for model, key in keys.items():
                if ident in self.pending.get(key, {}):
                    tasks[model] = self.pending[key][ident]
                elif cached := ready_result(clip, current_key(clip, key)):
                    tasks[model] = Task("done", cached["id"], cached=True)
                else:
                    task = tasks[model] = Task()
                    self.pending.setdefault(key, {})[ident] = task
                    self.pool.submit(self._run, clip, model, configs[model], key, task)

            job = uuid.uuid4().hex
            self.jobs[job] = tasks
            if any(t.running for t in tasks.values()):
                self.active[request] = job
            return job

    def _run(self, clip, model, config, key, task):
        def progress(message):
            with self.lock:
                task.stage = (
                    "rendering"
                    if message.startswith(f"{model} · rendering")
                    else "processing"
                )

        with self.lock:
            if not task.running:
                return  # A shared prediction already failed.
        failure = None
        try:
            [result] = run([clip], model, config, progress=progress)
            stage, result_id, reused = "done", result["id"], result["cached"]
        except RenderError as exc:
            stage, result_id, reused = "error", exc.result_id, exc.cached
        except WorkerError as exc:
            failure = str(exc)
            stage, result_id, reused = "error", None, False
        except Exception:  # noqa: BLE001 - fail the job and release reservations
            stage, result_id, reused = "error", None, False

        with self.lock:
            # Distinct clips sharing a WAV need their own publication. The next
            # task reads the cache, unless this inference failed for all waiters.
            group = self.pending[key]
            del group[clip["id"]]
            if stage == "error" and task.stage == "processing":
                for other in group.values():
                    other.stage = "error"
                    other.error = failure
                group.clear()
            if not group:
                del self.pending[key]
            task.error = failure
            task.stage, task.result, task.cached = stage, result_id, reused
            for request, job in list(self.active.items()):
                if not any(t.running for t in self.jobs[job].values()):
                    del self.active[request]
