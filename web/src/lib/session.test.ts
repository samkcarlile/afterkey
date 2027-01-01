import { expect, test } from "bun:test";
import {
  annotationRequest,
  exportSnapshot,
  importBatch,
  linkedVersions,
  reconcile,
  recording,
  resolveResult,
  sessionLink,
} from "./session";

test("a partial job pins the exact returned version and preserves other selections", () => {
  const versions = [
    { model: "kasper", id: "another-client" },
    { model: "kasper", id: "mine" },
    { model: "transkun", id: "prior" },
  ] as const;
  const selection = { transkun: "prior" };
  const selected = reconcile(selection, { kasper: "mine" });
  expect(selected).toEqual({ kasper: "mine", transkun: "prior" });
  expect(resolveResult(versions, "kasper", selected.kasper)).toBe(versions[1]);
  expect(resolveResult(versions, "kasper", "missing")).toBeUndefined();
});

test("never write an unreadable annotation set, include the observed revision on every write", () => {
  expect(() => annotationRequest([], null)).toThrow();
  expect(annotationRequest([], "earlier").headers["If-Match"]).toBe("earlier");
});

test("missing explicit links stay missing, stale remembered recordings can fall back", () => {
  const library = [{ id: "valid" }];
  expect(recording(library, "gone", true)).toBeUndefined();
  expect(recording(library, "gone", false)).toBe(library[0]);
});

test("one failed upload does not skip later recordings", async () => {
  const imported: string[] = [];
  const errors = await importBatch(
    ["a", "bad", "b"].map((name) => new File([], name)),
    async (file) => {
      if (file.name === "bad") throw new Error("cannot decode");
      imported.push(file.name);
    },
  );
  expect(imported).toEqual(["a", "b"]);
  expect(errors).toEqual(["bad: cannot decode"]);
});

test("failed models without a prior selection never pick another client's result", () => {
  const selected = reconcile({}, { kasper: "mine" });
  const versions = [{ model: "transkun", id: "unrelated" }] as const;
  expect(resolveResult(versions, "transkun", selected.transkun)).toBeUndefined();
});

test("an open export keeps the chosen version through a job completion", () => {
  const current = { kasper: { id: "first" } };
  const dialog = exportSnapshot(current, "transkun");
  current.kasper = { id: "second" };
  expect(dialog).toEqual({ initial: "kasper", results: { kasper: { id: "first" } } });
  expect(exportSnapshot({}, "kasper")).toBeUndefined();
});

test("the server preference wins until an exact link pins a saved result", () => {
  const history = [
    { model: "kasper", id: "older", preferred: false },
    { model: "kasper", id: "new-default", preferred: true },
  ] as const;
  expect(resolveResult(history, "kasper")?.id).toBe("new-default");
  const url = sessionLink("https://example.test/?clip=abc&start=1&end=6", "abc", {
    kasper: "older",
    transkun: "other",
  });
  expect(url.searchParams.get("start")).toBe("1");
  const picks = linkedVersions(url.searchParams, "abc");
  expect(picks).toEqual({ kasper: "older", transkun: "other" });
  expect(resolveResult(history, "kasper", picks.kasper)?.id).toBe("older");
  expect(linkedVersions(url.searchParams, "different")).toEqual({});
  expect(resolveResult(history, "kasper", "other")).toBeUndefined();
});
