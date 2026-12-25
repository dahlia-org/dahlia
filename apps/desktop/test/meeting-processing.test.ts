import { expect, test } from "bun:test";
import { detailPages, parentPage } from "../src/ui/settings/categories";
import { connector, isProcessingPage, processingEdges, processingPages, processingSources } from "../src/ui/settings/meeting-processing";

test("every recording detail page has exactly one diagram node", () => {
  expect<string[]>([...processingPages].sort()).toEqual([...detailPages.recording!].sort());
  expect(new Set(processingPages).size).toBe(processingPages.length);
  for (const page of processingPages) expect(parentPage(page)).toBe("recording");
  expect(isProcessingPage("subtitles")).toBe(true);
  expect(isProcessingPage("calendar")).toBe(false);
});

test("arrows follow the data from each source to the workspace steps", () => {
  expect(processingEdges).toEqual([
    ["audio","subtitles"], ["audio","recording"], ["video","screenshots"],
    ["recording","generation"], ["screenshots","vision"],
  ]);
  const nodes = new Set<string>([...processingSources.map(source=>source.id),...processingPages]);
  for (const [from,to] of processingEdges) expect(nodes.has(from) && nodes.has(to)).toBe(true);
});

test("connectors run straight within a row and bend between rows", () => {
  const source = {left:0, top:40, right:60, bottom:60};
  expect(connector(source,{left:120, top:35, right:200, bottom:65})).toBe("M66 50H114M109 46L114 50L109 54");
  expect(connector(source,{left:120, top:0, right:200, bottom:30})).toBe("M66 50H90V15H114M109 11L114 15L109 19");
});
