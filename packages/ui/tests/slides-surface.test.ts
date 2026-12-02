import { describe, expect, it } from "vitest";
import { nextIndex, palette, runs, straight } from "../src/content-surface/slides";

describe("slides surface", () => {
  it("fills theme colors and falls back to navy", () => {
    const navy = palette("navy");
    expect(navy.NAVY).toBe("#1B3139");
    expect(navy.HEAD).toBe("#1B3139");
    expect(navy.TEXT).toBe("#303F47");
    expect(navy.CARD).toBe("#FFFFFF");
    expect(palette("company-template")).toEqual(navy);
    expect(palette(null)).toEqual(navy);
    const blue = palette("blue");
    expect([blue.HEAD, blue.TEXT, blue.SUB_ON_NAVY]).toEqual(["#0C559B", "#434343", "#D8DFE7"]);
  });

  it("reads slides/v1 markup, nested runs, and page links", () => {
    expect(runs("a **{32:48}** ***c*** `uv` [x](https://e.com) [p](#page_01) [q](#p12)<br>\\*")).toEqual([
      { text: "a " }, { bold: true, runs: [{ size: 32, runs: [{ text: "48" }] }] }, { text: " " },
      { bold: true, accent: true, runs: [{ text: "c" }] }, { text: " " }, { text: "uv", code: true }, { text: " " }, { text: "x", href: "https://e.com" },
      { text: " " }, { text: "p", page: "page_01" }, { text: " " }, { text: "q" }, { br: true }, { text: "*" },
    ]);
  });

  it("keeps the shown page by its id, clamps after a deletion, and follows appended pages from the last page", () => {
    expect(nextIndex(["a", "b", "c"], 1, ["c", "b", "a"], false)).toBe(1);
    expect(nextIndex(["a", "b", "c"], 2, ["a", "b"], false)).toBe(1);
    expect(nextIndex(["a", "b"], 1, ["a", "b", "c"], false)).toBe(2);
    expect(nextIndex(["a", "b", "c"], 2, ["x", "c", "a", "b"], false)).toBe(1);
    expect(nextIndex(["a", "b", "c"], 2, ["a", "x", "c", "b"], false)).toBe(2);
    expect(nextIndex(["a", "b", "c"], 2, ["c", "a", "b", "x"], false)).toBe(0);
    expect(nextIndex(["a", "b", "c"], 2, ["a", "b", "c", "x", "y"], false)).toBe(4);
    expect(nextIndex(["a", "b"], 0, ["a", "b", "c"], false)).toBe(0);
    expect(nextIndex(["a", "b"], 1, ["a", "b"], true)).toBe(0);
    expect(nextIndex(["a"], 0, [], false)).toBe(0);
  });

  it("joins boxes at the middle of their overlap, or diagonally when they do not overlap", () => {
    expect(straight({ x: 0, y: 0, w: 10, h: 20 }, { x: 30, y: 10, w: 10, h: 20 })).toEqual([{ x: 10, y: 15 }, { x: 30, y: 15 }]);
    expect(straight({ x: 0, y: 0, w: 20, h: 10 }, { x: 10, y: 30, w: 20, h: 10 })).toEqual([{ x: 15, y: 10 }, { x: 15, y: 30 }]);
    expect(straight({ x: 0, y: 0, w: 10, h: 10 }, { x: 30, y: 30, w: 10, h: 10 })).toEqual([{ x: 10, y: 5 }, { x: 30, y: 35 }]);
  });
});
