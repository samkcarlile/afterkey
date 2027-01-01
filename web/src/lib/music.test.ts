import { expect, test } from "bun:test";
import { clock, compare, windowAt } from "./music";
import { playhead } from "./transport";

test("wraps inside a 5s loop across many periods", () => {
  expect(playhead(11, 154, { start: 10, end: 15 }, 32)).toBe(10);
  expect(playhead(12, 1.5, null, 13)).toBe(13);
});
test("pairs repeated pitches just once, inclusive at 50 ms", () => {
  const n = { pitch: 60, start: 2, end: 3, velocity: 64 };
  expect(compare([n, { ...n, start: 2.03 }], [{ ...n, start: 2.05 }]).count).toBe(1);
  expect(compare([n], [{ ...n, start: 2.051 }]).count).toBe(0);
});
test("zoom bounds and time rollover", () => {
  expect(windowAt(0, 5, 60)).toEqual({ start: 0, end: 5 });
  expect(clock(59.9999)).toBe("01:00.000");
});
