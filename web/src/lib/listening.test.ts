import { expect, test } from "bun:test";
import { sources, switchTarget } from "./listening";

test("toggle returns to the last MIDI source", () => {
  expect(switchTarget("transkun", "transkun", sources)).toBe("original");
  expect(switchTarget("original", "transkun", sources)).toBe("transkun");
  expect(switchTarget("original", "kasper", sources)).toBe("kasper");
});
test("toggle skips missing or undecodable tracks", () => {
  expect(switchTarget("original", "kasper", ["original", "transkun"])).toBe("transkun");
  expect(switchTarget("original", "kasper", ["original"])).toBeUndefined();
  expect(switchTarget("kasper", "kasper", ["kasper"])).toBeUndefined();
});
