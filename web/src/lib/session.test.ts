import { expect, test } from "bun:test";
import {
  annotationRequest,
  exportSnapshot,
  importBatch,
  reconcile,
  recording,
  resolveResult,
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
