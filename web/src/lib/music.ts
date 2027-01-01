export type Model = "kasper" | "transkun";
export const models: readonly Model[] =
  import.meta.env.VITE_KASPER_ONLY === "1" ? ["kasper"] : ["kasper", "transkun"];
export type Source = Model | "original";
export const labels = { original: "Original", kasper: "Kasper", transkun: "Transkun" };
export type Span = { start: number; end: number };
export type Note = Span & { pitch: number; velocity: number };
export type Flag = Span & {
  pitch: number;
  model: string;
  kind: "missing" | "incorrect";
  text: string;
};
export type Result = {
  id: string;
  model: Model;
  notes: Note[];
  preferred: boolean;
  current_default: boolean;
  audio_available: boolean;
  seconds: number;
  peak_worker_rss_mb: number;
  config: Record<string, unknown>;
  requested: Record<string, unknown>;
  version: string;
};
export type Clip = {
  id: string;
  name: string;
  kind: "synthetic" | "real";
  duration: number;
  start: number;
};
export type Detail = Clip & {
  results: Result[];
  annotations: Flag[];
  annotation_revision: string | null;
};
export type Specs = Record<
  Model,
  { description: string; defaults: Record<string, unknown>; checkpoints: string[] }
>;
export const base = (id: string) => `/api/clips/${id}`;
export async function api<T>(path: string, init?: RequestInit): Promise<T> {
  const response = await fetch(path, init);
  if (!response.ok) {
    const msg = (await response.json().catch(() => null))?.detail;
    throw new Error(typeof msg === "string" ? msg : JSON.stringify(msg) || response.statusText);
  }
  return response.json();
}
export const send = (body: unknown, method = "POST") => ({
  method,
  headers: { "Content-Type": "application/json" },
  body: JSON.stringify(body),
});
export const clamp = (n: number, min: number, max: number) => Math.max(min, Math.min(max, n));
export const pitchName = (p: number) =>
  ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"][p % 12] +
  String(Math.floor(p / 12) - 1);
export function clock(t: number, precision = 3) {
  const n = Math.round(t * 10 ** precision) / 10 ** precision;
  return (
    String(Math.floor(n / 60)).padStart(2, "0") +
    ":" +
    (n % 60).toFixed(precision).padStart(precision ? precision + 3 : 2, "0")
  );
}
// Sorted per-pitch queues give maximum-cardinality matching at a fixed tolerance.
export function compare(a: Note[], b: Note[]) {
  const groups = new Map<number, Note[]>();
  const pair = new Map<Note, Note>();
  const order = (x: Note, y: Note) => x.start - y.start;
  for (const n of [...b].sort(order)) {
    let q = groups.get(n.pitch);
    if (!q) {
      q = [];
      groups.set(n.pitch, q);
    }
    q.push(n);
  }
  for (const n of [...a].sort(order)) {
    const q = groups.get(n.pitch);
    if (!q) continue;
    while (q[0] && q[0].start < n.start - 0.050000001) q.shift();
    if (q[0] && q[0].start <= n.start + 0.050000001) {
      const m = q.shift();
      if (m) {
        pair.set(n, m);
        pair.set(m, n);
      }
    }
  }
  return { pair, count: pair.size / 2, diff: [...a, ...b].filter((n) => !pair.has(n)).sort(order) };
}
export function windowAt(center: number, width: number, duration: number) {
  const span = clamp(width, 0.25, duration);
  const start = clamp(center - span / 2, 0, duration - span);
  return { start, end: Math.min(start + span, duration) };
}
