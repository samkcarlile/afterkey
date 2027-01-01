import { type Model, models, type Source } from "./music";

export const sources: Source[] = ["original", ...models];
export const sourceLabels = {
  original: "Original audio",
  kasper: "Kasper MIDI",
  transkun: "Transkun MIDI",
};

export function switchTarget(source: Source, last: Model, available: Source[]): Source | undefined {
  if (source !== "original") return available.includes("original") ? "original" : undefined;
  return available.includes(last) ? last : models.find((m) => available.includes(m));
}
