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
        return self._submit([clip], configs)[0]

    def submit_kasper(self, clips):
        return self._submit(clips, {"kasper": {}})

    def _submit(self, clips, configs):
        # Resolve the whole request before reserving any tasks. A missing
        # recording can then be isolated by retrying the entries separately.
        requests = [
            (clip, {m: inference_key(clip, m, c) for m, c in configs.items()})
            for clip in clips
        ]
        tickets = []
        work = {model: [] for model in configs}
        with self.lock:
            ready = {
                (clip["id"], key): ready_result(clip, current_key(clip, key))
                for clip, keys in requests
                for key in keys.values()
                if clip["id"] not in self.pending.get(key, {})
            }
            for clip, keys in requests:
                ident = clip["id"]
                request = (ident, frozenset(keys.items()))
                if request in self.active:
                    tickets.append(self.active[request])
                    continue

                tasks = {}
                for model, key in keys.items():
                    if ident in self.pending.get(key, {}):
                        tasks[model] = self.pending[key][ident]
                    elif cached := ready[ident, key]:
                        tasks[model] = Task("done", cached["id"], cached=True)
                    else:
                        task = tasks[model] = Task()
                        self.pending.setdefault(key, {})[ident] = task
                        work[model].append((clip, key, task))

                job = uuid.uuid4().hex
                self.jobs[job] = tasks
                if any(t.running for t in tasks.values()):
                    self.active[request] = job
                tickets.append(job)

            for model, items in work.items():
                if not items:
                    continue
                # The worker returns after the last recording. Limit how much
                # extra audio can stand between the first drop and its MIDI.
                if len(items) > 1 and sum(c["duration"] for c, _, _ in items) > 30:
                    for item in items:
                        self.pool.submit(self._run, model, configs[model], [item])
                else:
                    self.pool.submit(self._run, model, configs[model], items)
        return tickets

    def _run(self, model, config, items):
        def progress(message):
            with self.lock:
                for _, _, task in items:
                    task.stage = (
                        "rendering"
                        if message.startswith(f"{model} · rendering")
                        else "processing"
                    )

        with self.lock:
            # An earlier job may already have failed for the same prediction.
            items = [item for item in items if item[2].running]
            if not items:
                return
        try:
            results = run(
                [clip for clip, _, _ in items],
                model,
                config,
                progress=progress,
                isolate_publication=True,
            )
        except Exception as exc:  # noqa: BLE001 - release every reservation
            if len(items) > 1:
                # Separate a bad input from its neighbors. Completed cache
                # entries remain reusable under the same worker lock.
                with self.lock:
                    for _, _, task in items:
                        task.stage = "queued"
                for item in items:
                    self._run(model, config, [item])
                return
            results = [exc]

        with self.lock:
            for (clip, key, task), result in zip(items, results, strict=True):
                if isinstance(result, Exception):
                    if isinstance(result, RenderError):
                        task.result, task.cached = result.result_id, result.cached
                    if isinstance(result, WorkerError):
                        task.error = str(result)
                    stage = "error"
                else:
                    task.result, task.cached = result["id"], result["cached"]
                    stage = "done"

                # A render error belongs only to one document. A failed
                # inference also fails waiters sharing the same canonical WAV.
                group = self.pending[key]
                del group[clip["id"]]
                if stage == "error" and task.stage == "processing":
                    for other in group.values():
                        other.stage = "error"
                        other.error = task.error
                    group.clear()
                if not group:
                    del self.pending[key]
                task.stage = stage

            for request, job in list(self.active.items()):
                if not any(t.running for t in self.jobs[job].values()):
                    del self.active[request]
