import type { Detail, Flag, Model, Note } from "./music";
import { annotationRequest } from "./session";

export function draftFlag(
  model: Model,
  notes: Note[],
  t: number,
  pitch: number,
  duration: number,
): Flag {
  const hit = notes.find((n) => n.pitch === pitch && n.start <= t && n.end >= t);
  return {
    model,
    pitch,
    start: hit?.start ?? Math.max(0, Math.min(t, duration - 0.001)),
    end: Math.min(hit?.end ?? t + 0.25, duration),
    kind: hit ? "incorrect" : "missing",
    text: "",
  };
}

type Flags = Pick<Detail, "annotations" | "annotation_revision">;

export async function saveFlags(
  items: Flag[],
  revision: string | null,
  put: (request: RequestInit) => Promise<Flags>,
  reload: () => Promise<unknown>,
) {
  const request = annotationRequest(items, revision);
  try {
    return await put(request);
  } catch (error) {
    // A conflict requires a fresh revision. Never replay the stale list.
    await reload();
    throw error;
  }
}
