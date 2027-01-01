import type { UseQueryResult } from "@tanstack/react-query";
import { useEffect, useMemo, useRef, useState } from "react";
import { api, base, type Detail, type Model, models, type Result, send } from "@/lib/music";
import {
  type Job,
  linkedVersions,
  reconcile,
  resolveResult,
  type Selection,
  sessionLink,
} from "@/lib/session";
import { finishSelection, pollJob, verifyVersions } from "@/lib/transcription";

export function useTranscription(
  id: string,
  detail: UseQueryResult<Detail>,
  fail: (message: string) => void,
) {
  const { data, refetch } = detail;
  const [picked, pick] = useState<Selection>(() =>
    linkedVersions(new URLSearchParams(location.search), id),
  );
  const results: Partial<Record<Model, Result>> = useMemo(
    () =>
      Object.fromEntries(models.map((m) => [m, data && resolveResult(data.results, m, picked[m])])),
    [data, picked],
  );
  const kasper = results.kasper?.id;
  const transkun = results.transkun?.id;
  const [progress, update] = useState("");
  const active = useRef<{ controller: AbortController; changed: Set<Model> } | null>(null);
  useEffect(() => () => active.current?.controller.abort(), []);
  useEffect(() => {
    if (!data) return;
    history.replaceState(null, "", sessionLink(location.href, id, { kasper, transkun, ...picked }));
  }, [id, data, kasper, transkun, picked]);

  function onPick(model: Model, result: Result) {
    active.current?.changed.add(model);
    pick((current) => ({ ...current, [model]: result.id }));
  }

  async function perform(
    label: string,
    request: (signal: AbortSignal) => Promise<Job | undefined>,
  ) {
    if (!data || active.current) return;
    const controller = new AbortController();
    const { signal } = controller;
    const changed = new Set<Model>();
    active.current = { controller, changed };
    // Freeze implicit preferences while refetching results from a shared library.
    pick((current) => reconcile({ kasper, transkun, ...current }, {}));
    update(label);
    fail("");
    try {
      const job = await request(signal);
      signal.throwIfAborted();
      // Pin exact IDs even if the follow-up detail request fails.
      if (job) pick((current) => finishSelection(current, job.results, changed));
      const fresh = await refetch({ throwOnError: true });
      signal.throwIfAborted();
      if (job) {
        verifyVersions(job.results, fresh.data?.results ?? []);
        if (job.status === "error") fail(job.message);
      }
    } catch (e) {
      if (!signal.aborted) fail(e instanceof Error ? e.message : "Unexpected error");
    } finally {
      active.current = null;
      if (!signal.aborted) update("");
    }
  }

  function repair(key: string) {
    return perform("Rendering listening audio", async (signal) => {
      const result = await api<{ id: string }>(`${base(id)}/render/${key}`, {
        method: "POST",
        signal,
      });
      if (result.id !== key) throw new Error("Unexpected listening version.");
      return undefined;
    });
  }

  function run(configs: Record<string, unknown>) {
    return perform("Queued", async (signal) => {
      const { job } = await api<{ job: string }>(`${base(id)}/run`, {
        ...send({ configs }),
        signal,
      });
      return pollJob(signal, () => api<Job>(`/api/jobs/${job}`, { signal }), update);
    });
  }

  const missing =
    data && !progress ? models.filter((m) => typeof picked[m] === "string" && !results[m]) : [];
  return { results, progress, run, repair, onPick, missing };
}
