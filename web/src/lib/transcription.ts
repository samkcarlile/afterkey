import { type Model, models } from "./music";
import { type Job, reconcile, type Selection } from "./session";

// A manual choice made after submission is newer than the job's intent.
export function finishSelection(
  current: Selection,
  returned: Job["results"],
  changed: ReadonlySet<Model>,
) {
  const next = reconcile(current, returned);
  for (const model of changed) next[model] = current[model];
  return next;
}

export function verifyVersions(
  requested: Job["results"],
  versions: readonly { id: string; model: Model }[],
) {
  for (const model of models) {
    const id = requested[model];
    if (id && !versions.some((result) => result.model === model && result.id === id))
      throw new Error("Job result unavailable.");
  }
}

function delay(signal: AbortSignal, interval: number) {
  return new Promise<void>((resolve, reject) => {
    signal.throwIfAborted();
    const abort = () => {
      clearTimeout(timer);
      reject(signal.reason);
    };
    const timer = setTimeout(() => {
      signal.removeEventListener("abort", abort);
      resolve();
    }, interval);
    signal.addEventListener("abort", abort, { once: true });
  });
}

export async function pollJob(
  signal: AbortSignal,
  next: () => Promise<Job>,
  progress: (message: string) => void,
  interval = 800,
) {
  for (;;) {
    await delay(signal, interval);
    const job = await next();
    signal.throwIfAborted();
    if (job.status !== "running") return job;
    progress(job.message);
  }
}
