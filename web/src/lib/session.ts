import { type Flag, type Model, models, type Result, send } from "./music";

// Undefined follows the library default. Null explicitly keeps a model unselected.
export type Selection = Partial<Record<Model, string | null>>;
export type Job = {
  status: "running" | "done" | "error";
  message: string;
  results: Partial<Record<Model, string>>;
};

export function reconcile(current: Selection, returned: Job["results"]): Selection {
  return {
    kasper: returned.kasper ?? current.kasper ?? null,
    transkun: returned.transkun ?? current.transkun ?? null,
  };
}

export function resolveResult<
  T extends Pick<Result, "id" | "model"> & Partial<Pick<Result, "preferred">>,
>(history: readonly T[], model: Model, id?: string | null) {
  const list = history.filter((r) => r.model === model);
  if (id !== undefined) return list.find((r) => r.id === id);
  return list.find((r) => r.preferred) ?? list[0];
}

export function annotationRequest(items: Flag[], revision: string | null) {
  if (!revision) throw new Error("Cannot save until flags are loaded.");
  const request = send(items, "PUT");
  return { ...request, headers: { ...request.headers, "If-Match": revision } };
}

export function recording<T extends { id: string }>(
  clips: T[] | undefined,
  id: string | null,
  explicit: boolean,
) {
  return clips?.find((c) => c.id === id) ?? (explicit ? undefined : clips?.[0]);
}

export async function importBatch(files: File[], upload: (file: File) => Promise<void>) {
  const errors: string[] = [];
  for (const file of files) {
    try {
      await upload(file);
    } catch (e) {
      errors.push(`${file.name}: ${e instanceof Error ? e.message : "Import failed"}`);
    }
  }
  return errors;
}

export function exportSnapshot<T extends Pick<Result, "id">>(
  results: Partial<Record<Model, T>>,
  preferred: Model,
) {
  const initial: Model = results[preferred] ? preferred : results.kasper ? "kasper" : "transkun";
  if (!results[initial]) return undefined;
  return { initial, results: { ...results } };
}

export function linkedVersions(query: URLSearchParams, clip: string): Selection {
  const picked: Selection = {};
  if (query.get("clip") === clip)
    for (const m of models) {
      const id = query.get(m);
      if (id !== null) picked[m] = id === "-" ? null : id;
    }
  return picked;
}

export function sessionLink(href: string, clip: string, picked: Selection) {
  const url = new URL(href);
  url.searchParams.set("clip", clip);
  for (const m of models) {
    const id = picked[m];
    if (id === undefined) url.searchParams.delete(m);
    else url.searchParams.set(m, id ?? "-");
  }
  return url;
}
