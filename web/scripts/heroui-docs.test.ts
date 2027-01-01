import { expect, test } from "bun:test";
import { components, show } from "./heroui-docs";

test("locate compound components and inspect pinned variants", async () => {
  expect(components("ButtonGroup")).toContain("button-group");
  const button = await show("Button");
  expect(button).toContain("ButtonRootProps");
  expect(button).toContain("ghost:");
  expect(show("../")).rejects.toThrow("Unknown component");
});
