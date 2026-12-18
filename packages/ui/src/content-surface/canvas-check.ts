import "./canvas-check-globals";
import { compileCanvas } from "@mats16/kumu/canvas";

// JavaScriptCore drains promise jobs at the end of the call. ELK schedules its layout through timers in browsers.
if (typeof setTimeout === "undefined") Object.assign(globalThis, {
  setTimeout: (task: () => void) => Promise.resolve().then(task),
  clearTimeout() {},
});

export async function checkCanvas(source: Record<string, unknown>): Promise<string | null> {
  const { canvas, diagnostics } = await compileCanvas(source);
  return diagnostics.find((item) => item.severity === "error")?.message ?? (canvas ? null : "Canvas compilation failed");
}
