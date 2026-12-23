import { expect, test } from "bun:test";
import { setupStep, setupSteps } from "../src/ui/settings/setup-progress";

test("the guide restores only known steps or completion, never an arbitrary settings destination", () => {
  for (const step of [...setupSteps, "done"] as const) expect(setupStep(step)).toBe(step);
  for (const value of [null, "", "backup", "agent", "constructor", "{\"step\":\"calendar\"}"]) {
    expect(setupStep(value)).toBeUndefined();
  }
});
