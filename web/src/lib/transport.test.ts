import { expect, test } from "bun:test";
import { playbackSource, Transport } from "./transport";

function clock() {
  const starts: { buffer: AudioBuffer; when: number; offset: number; stopped: boolean }[] = [];
  const gains: { value: number; time: number }[][] = [];
  const ctx = {
    currentTime: 0,
    resume() {},
    createGain() {
      const targets: { value: number; time: number }[] = [];
      gains.push(targets);
      return {
        gain: {
          setTargetAtTime(value: number, time: number) {
            targets.push({ value, time });
          },
          cancelScheduledValues(time: number) {
            while (targets.length && (targets.at(-1)?.time ?? 0) >= time) targets.pop();
          },
        },
        connect() {},
        disconnect() {},
      };
    },
    createBufferSource() {
      const node = {
        buffer: {} as AudioBuffer,
        when: 0,
        offset: 0,
        stopped: false,
        connect(gain: GainNode) {
          return gain;
        },
        disconnect() {},
        start(when: number, offset: number) {
          node.when = when;
          node.offset = offset;
          starts.push(node);
        },
        stop() {
          node.stopped = true;
        },
      };
      return node;
    },
  };
  return { ctx, starts, gains, tr: new Transport(ctx as unknown as AudioContext, 20) };
}

test("replacing one MIDI track preserves the other source across a wrap and repair", async () => {
  const { ctx, starts, tr } = clock();
  const original = {} as AudioBuffer,
    a = {} as AudioBuffer,
    b = {} as AudioBuffer;
  tr.load("original", original);
  tr.load("kasper", a, []);
  tr.load("transkun", b, []);
  await tr.setInstrument("grand");
  tr.setLoop({ start: 4, end: 9 });
  tr.listen("transkun");
  tr.play();
  ctx.currentTime = 5.51;
  expect(tr.time()).toBeCloseTo(4.5);
  tr.unload("kasper");
  expect(starts.find((s) => s.buffer === a)?.stopped).toBe(true);
  expect(tr.available()).toEqual(["original", "transkun"]);
  tr.load("kasper", a, []);
  await tr.setInstrument("grand");
  expect(starts).toHaveLength(4);
  expect(starts[3]?.buffer).toBe(a);
  expect(starts[3]?.offset).toBeCloseTo(4.512);
  expect(starts[3]?.when).toBeCloseTo(5.522);
  expect(starts.find((s) => s.buffer === original)?.stopped).toBe(false);
  expect(starts.find((s) => s.buffer === b)?.stopped).toBe(false);
  expect(tr.time()).toBeCloseTo(4.5);
  expect(tr.source).toBe("transkun");
  expect(tr.playing).toBe(true);
  tr.dispose();
  expect(starts.every((s) => s.stopped)).toBe(true);
});

test("switching immediately after a track joins cancels its future gain ramp", async () => {
  const { ctx, tr, gains } = clock();
  tr.load("original", {} as AudioBuffer);
  tr.play();
  ctx.currentTime = 1;
  tr.listen("kasper");
  tr.load("kasper", {} as AudioBuffer);
  await tr.setInstrument("grand");
  expect(gains.at(-1)).toEqual([{ value: 1, time: 1.012 }]);
  tr.listen("original");
  expect(gains.at(-1)).toEqual([{ value: 0, time: 1 }]);
  tr.dispose();
});

test("a stale instrument render cannot restore a removed version", async () => {
  const { tr } = clock();
  tr.load("kasper", {} as AudioBuffer);
  const render = tr.setInstrument("grand");
  tr.unload("kasper");
  await render;
  expect(tr.available()).toEqual([]);
  tr.dispose();
});

test("only a failed or absent source can fall back to a different ready track", () => {
  expect(playbackSource("original", ["kasper"], ["original"])).toEqual({
    source: "original",
    loading: true,
  });
  expect(playbackSource("kasper", ["original"], ["kasper"])).toEqual({
    source: "kasper",
    loading: true,
  });
  expect(playbackSource("kasper", ["original"], [])).toEqual({
    source: "original",
    loading: false,
  });
  expect(playbackSource("original", ["original"], ["kasper"])).toEqual({
    source: "original",
    loading: false,
  });
});
test("removing the audible track pauses at the audio clock", async () => {
  const { ctx, tr } = clock();
  tr.load("original", {} as AudioBuffer);
  tr.load("transkun", {} as AudioBuffer);
  await tr.setInstrument("grand");
  tr.listen("transkun");
  tr.play();
  ctx.currentTime = 2;
  tr.unload("transkun");
  expect(tr.playing).toBe(false);
  ctx.currentTime = 8;
  expect(tr.time()).toBeCloseTo(1.99);
  expect(tr.available()).toEqual(["original"]);
  tr.dispose();
});
