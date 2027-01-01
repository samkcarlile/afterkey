import { expect, test } from "bun:test";
import { matchEnergy } from "./instruments";

test("match MIDI instrument energy to grand with headroom", () => {
  const signal = Float32Array.of(0, -1, 1);
  matchEnergy(signal, Float32Array.of(0, 0.25, 0.25));
  expect([...signal]).toEqual([0, -0.25, 0.25]);
  matchEnergy(signal, Float32Array.of(1, 1, 1));
  expect(signal[2]).toBeCloseTo(0.97);
  const silent = new Float32Array(2);
  matchEnergy(silent, signal);
  expect([...silent]).toEqual([0, 0]);
});
