import { expect, test } from "bun:test";
import { finishSelection, pollJob, verifyVersions } from "./transcription";

test("manual picks made during a run survive its completion", () => {
  const next = finishSelection(
    { kasper: "old", transkun: "manual" },
    { kasper: "mine", transkun: "late" },
    new Set(["transkun"]),
  );
  expect(next).toEqual({ kasper: "mine", transkun: "manual" });
});

test("verify the exact model and version, even for a partial job", async () => {
  const messages: string[] = [];
  let calls = 0;
  const job = await pollJob(
    new AbortController().signal,
    async () =>
      ++calls === 1
        ? { status: "running", message: "processing", results: {} }
        : { status: "error", message: "transkun failed", results: { kasper: "mine" } },
    (message) => messages.push(message),
    0,
  );
  expect(messages).toEqual(["processing"]);
  expect(job.status).toBe("error");
  expect(job.results).toEqual({ kasper: "mine" });
  verifyVersions(job.results, [{ model: "kasper", id: "mine" }]);
  expect(() => verifyVersions(job.results, [{ model: "transkun", id: "mine" }])).toThrow();
});

test("leaving a session cancels its timer without cancelling the backend job", async () => {
  const controller = new AbortController();
  const polling = pollJob(
    controller.signal,
    async () => {
      throw new Error("unexpected request");
    },
    () => {},
  );
  controller.abort(new Error("unmounted"));
  await expect(polling).rejects.toThrow("unmounted");
});

test("a late response after unmount cannot publish progress or results", async () => {
  const controller = new AbortController();
  const messages: string[] = [];
  const polling = pollJob(
    controller.signal,
    async () => {
      controller.abort(new Error("unmounted"));
      return { status: "done", message: "ready", results: { kasper: "late" } };
    },
    (message) => messages.push(message),
    0,
  );
  await expect(polling).rejects.toThrow("unmounted");
  expect(messages).toEqual([]);
});
