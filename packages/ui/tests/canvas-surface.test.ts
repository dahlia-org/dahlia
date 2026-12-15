import { compileCanvas } from "@mats16/kumu/canvas";
import { renderCanvasToSvg } from "@mats16/kumu/viewer";
import { expect, it } from "vitest";
import { checkCanvas } from "../src/content-surface/canvas-check";

const source = {
  apiVersion: "canvas/v1", kind: "canvas", name: "Plan",
  groups: [{ id: "work", title: "Work" }],
  nodes: [{ id: "a", type: "card", title: "Start", group: "work", icon: "tabler:cloud" }, { id: "b", type: "card", title: "End" }],
  edges: [{ id: "ab", from: "a", to: "b", label: "ship" }],
};

it("compiles a connected board and crops a group from the same scene", async () => {
  expect(await checkCanvas(source)).toBeNull();
  const { canvas } = await compileCanvas(source);
  const icon = (name: string) => name === "tabler:cloud" ? "data:image/svg+xml,cloud" : null;
  const svg = renderCanvasToSvg(canvas!, { resolveIcon: icon });
  expect(svg).toContain("data:image/svg+xml,cloud");
  expect(svg).toContain("ship");
  expect(renderCanvasToSvg(canvas!, { crop: "work" })).not.toEqual(renderCanvasToSvg(canvas!));
});

it("rejects invalid references and legacy blocks", async () => {
  expect(await checkCanvas({ ...source, nodes: source.nodes.slice(0, 1) })).toMatch(/unknown endpoint/);
  expect(await checkCanvas({ apiVersion: "canvas/v1", blocks: [] })).toBeTruthy();
});
