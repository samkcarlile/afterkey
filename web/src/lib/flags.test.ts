import { expect, test } from "bun:test";
import { draftFlag, saveFlags } from "./flags";

test("flag captures the selected attack and keeps missing notes within the clip", () => {
  const note = { start: 1, end: 1.5, pitch: 60, velocity: 80 };
  expect(draftFlag("kasper", [note], 1.2, 60, 2)).toMatchObject({
    kind: "incorrect",
    start: 1,
    end: 1.5,
  });
  expect(draftFlag("transkun", [note], 2, 62, 2)).toMatchObject({
    kind: "missing",
    start: 1.999,
    end: 2,
  });
});

test("a failed save refreshes once without discarding the draft or replaying the edit", async () => {
  const draft = { ...draftFlag("kasper", [], 1, 60, 2), text: "quiet" };
  const calls: string[] = [];
  const save = (revision: string | null) =>
    saveFlags(
      [draft],
      revision,
      async (request) => {
        calls.push(new Headers(request.headers).get("If-Match") ?? "");
        throw Error("Conflict");
      },
      async () => {
        calls.push("reload");
      },
    );
  await expect(save(null)).rejects.toThrow("Cannot save");
  expect(calls).toEqual([]);
  await expect(save("stale")).rejects.toThrow("Conflict");
  expect(calls).toEqual(["stale", "reload"]);
  expect(draft.text).toBe("quiet");
});
