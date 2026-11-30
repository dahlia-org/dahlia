import { describe, expect, it } from "vitest";
import { arrowSides, barFormat, barTicks, frameMetrics, ganttLanes, htmlDocument, inline, layoutFrame, lucideKey, paragraphs, route, tableColumns, type CanvasBlock } from "../src/content-surface/canvas";

describe("canvas surface", () => {
  it("splits text into paragraphs and bullet lists", () => {
    expect(paragraphs("Intro\n- one\n- two\n\nAfter")).toEqual([
      { text: "Intro" }, { bullets: ["one", "two"] }, { text: "After" },
    ]);
  });

  it("marks bold and http links, and leaves other schemes as text", () => {
    expect(inline("a **b** [c](https://example.com/x) [d](javascript:alert(1))")).toEqual([
      { text: "a " }, { text: "b", bold: true }, { text: " " }, { text: "c", href: "https://example.com/x" },
      { text: " [d](javascript:alert(1))" },
    ]);
  });

  it("reads the rest of the slides/v1 markup", () => {
    expect(inline("***hot*** {32:48} `uv` a<br>b \\*x")).toEqual([
      { text: "hot", bold: true, emphasis: true }, { text: " " }, { text: "48", big: true }, { text: " " }, { text: "uv" },
      { text: " a" }, { text: "", br: true }, { text: "b " }, { text: "*" }, { text: "x" },
    ]);
  });

  it("finds Lucide's icon data by the kebab-case name", async () => {
    const { icons } = await import("lucide");
    expect(lucideKey("lucide:cloud-upload")).toBe("CloudUpload");
    for (const name of ["database", "arrow-down-0-1", "circle-check"]) {
      expect(icons[lucideKey(`lucide:${name}`) as keyof typeof icons]).toBeDefined();
    }
  });

  it("places merged table cells as HTML does", () => {
    expect(tableColumns([[{ text: "a", rowspan: 2 }, { text: "b", colspan: 2 }], ["c", "d"], ["e", "f", "g"]])).toEqual([[0, 1], [1, 2], [0, 1, 2]]);
  });

  it("moves overlapping gantt bars to lower lanes", () => {
    expect(ganttLanes([{ from: 1, to: 2 }, { from: 2, to: 3 }, { from: 3, to: 4 }, { from: 4, to: 4 }])).toEqual([0, 1, 0, 1]);
  });

  it("picks round axis steps and shared decimal places", () => {
    expect(barTicks(91, 100)).toEqual([0, 20, 40, 60, 80, 100]);
    expect(barTicks(180)).toEqual([0, 50, 100, 150, 200]);
    expect(barTicks(7, 7)).toEqual([0, 1, 2, 3, 4, 5, 6, 7]);
    expect(barTicks(99.5, 99.5)).toEqual([0, 20, 40, 60, 80]);
    const format = barFormat([4, 4.3]);
    expect([format(4), format(4.3)]).toEqual(["4.0", "4.3"]);
    expect(barFormat([0.1 + 0.2])(0.1 + 0.2)).toBe(String(0.1 + 0.2));
    const small = barFormat([1e-7, 2e-7]);
    expect([small(1e-7), small(2e-7)]).toEqual(["1e-7", "2e-7"]);
    expect(barFormat([1e21])(1e21)).toBe("1e+21");
  });

  it("puts a policy that blocks every load before the html", () => {
    expect(htmlDocument("<img src=x>")).toMatch(/^<meta http-equiv="Content-Security-Policy" content="default-src 'none';.*<img src=x>$/);
  });

  it("routes lines between the sides the writer chose", () => {
    const a = { x: 0, y: 0 }, b = { x: 100, y: 0 }, c = { x: 100, y: 40 };
    expect(route(a, "right", b, "left")).toEqual([a, b]);
    expect(route(a, "right", c, "left")).toEqual([a, { x: 50, y: 0 }, { x: 50, y: 40 }, c]);
    // A label on the first leg moves the bend, keeping a short last leg.
    expect(route(a, "right", c, "left", 80)).toEqual([a, { x: 80, y: 0 }, { x: 80, y: 40 }, c]);
    expect(route(a, "right", c, "top")).toEqual([a, { x: 100, y: 0 }, c]);
    expect(route(a, "bottom", c, "left")).toEqual([a, { x: 0, y: 40 }, c]);
    expect(route(a, "top", b, "top")).toEqual([a, { x: 0, y: -14 }, { x: 100, y: -14 }, b]);
    expect(route({ x: 0, y: 0 }, "bottom", { x: 0, y: 60 }, "top")).toEqual([{ x: 0, y: 0 }, { x: 0, y: 60 }]);
  });

  it("joins cells apart in columns left to right, and cells in one column top to bottom", () => {
    expect(arrowSides({ col: 1, row: 1 }, { col: 2, row: 3 })).toEqual(["right", "left"]);
    expect(arrowSides({ col: 2, row: 1 }, { col: 1, row: 1 })).toEqual(["left", "right"]);
    expect(arrowSides({ col: 1, row: 2 }, { col: 1, row: 1, colspan: 2 })).toEqual(["top", "bottom"]);
    expect(arrowSides({ col: 1, row: 1 }, { col: 2, row: 1 }, "bottom", "bottom")).toEqual(["bottom", "bottom"]);
  });

  it("keeps aligned and unequal-span outward detours clear and inside the width budget", () => {
    const cases: CanvasBlock[][] = [
      ...[false, true].map((vertical): CanvasBlock[] => [
        { type: "card", id: "a", head: "A", col: 1, row: 1 },
        { type: "card", id: "b", head: "B", col: vertical ? 1 : 2, row: vertical ? 2 : 1 },
        { type: "arrow", from: vertical ? "a.top" : "a.left", to: vertical ? "b.bottom" : "b.right" },
      ]),
      [
        { type: "card", id: "a", head: "A", col: 1, row: 2 },
        { type: "card", id: "b", head: "B", col: 1, row: 1, colspan: 2 },
        { type: "arrow", from: "a.right", to: "b.left" },
      ],
      [
        { type: "card", id: "a", head: "A", col: 2, row: 1 },
        { type: "card", id: "b", head: "B", col: 1, row: 1, rowspan: 2 },
        { type: "arrow", from: "a.bottom", to: "b.top" },
      ],
      [
        { type: "card", id: "a", head: "A", col: 1, row: 1 },
        { type: "card", id: "b", head: "B", col: 1, row: 2 },
        { type: "arrow", from: "a.left", to: "b.right" },
      ],
    ];
    const directions = cases.flatMap(items => [items, [items[0]!, items[1]!, { ...items[2]!, from: items[2]!.to, to: items[2]!.from }]]);
    for (const items of directions) {
      for (const label of [undefined, { w: 100, h: 16 }, { w: 100, h: 24 }, { w: 100, h: 60 }]) {
        const layout = layoutFrame(items, 888, measure, () => [label]);
        const points = layout.arrows[0]!.points;
        const from = items[2]!.from!, to = items[2]!.to!;
        const axis = from.endsWith("top") || from.endsWith("bottom") ? "y" : "x";
        expect(Math.sign(points[1]![axis] - points[0]![axis])).toBe(from.endsWith("top") || from.endsWith("left") ? -1 : 1);
        expect(Math.sign(points.at(-2)![axis] - points.at(-1)![axis])).toBe(to.endsWith("top") || to.endsWith("left") ? -1 : 1);
        expect(layout.width).toBeLessThanOrEqual(888);
        const placedLabel = layout.arrows[0]!.label;
        if (placedLabel) {
          expect(placedLabel.x).toBeGreaterThanOrEqual(frameMetrics.margin);
          expect(placedLabel.x + placedLabel.w).toBeLessThanOrEqual(888 - frameMetrics.margin);
        }
        for (const rect of layout.rects.slice(0, 2)) {
          const box = rect!;
          if (placedLabel) {
            const overlaps = placedLabel.x < box.x + box.w && placedLabel.x + placedLabel.w > box.x
              && placedLabel.y < box.y + box.h && placedLabel.y + placedLabel.h > box.y;
            expect(overlaps).toBe(false);
          }
          for (let i = 1; i < points.length; i++) {
            const a = points[i - 1]!, b = points[i]!;
            const crosses = a.y === b.y
              ? a.y > box.y && a.y < box.y + box.h && Math.max(a.x, b.x) > box.x && Math.min(a.x, b.x) < box.x + box.w
              : a.x > box.x && a.x < box.x + box.w && Math.max(a.y, b.y) > box.y && Math.min(a.y, b.y) < box.y + box.h;
            expect(crosses).toBe(false);
          }
        }
      }
    }
  });

  const { rowGap, pad, boxHead, margin, lead } = frameMetrics;
  const measure = (widths: number[]) => widths.map(() => 40);

  it.each([undefined, "bent"] as const)("preserves intermediate-card clearance with route %s", (route) => {
    const layout = layoutFrame([
      { type: "card", id: "a", col: 2, row: 1, head: "A" },
      { type: "card", id: "middle", col: 2, row: 2, head: "Middle" },
      { type: "card", id: "b", col: 1, row: 5, head: "B" },
      { type: "arrow", from: "a", to: "b", label: "Two\nlines", route },
    ], 888, () => [32, 32, 32], () => [{ w: 50, h: 36 }]);
    const middle = layout.rects[1]!;
    const arrow = layout.arrows[0]!;
    const label = arrow.label!;
    expect(middle.y - layout.rects[0]!.y).toBe(32 + frameMetrics.rowGap);
    expect(arrow.points.every(point => point.x <= middle.x)).toBe(true);
    const overlaps = label.x < middle.x + middle.w && label.x + label.w > middle.x
      && label.y < middle.y + middle.h && label.y + label.h > middle.y;
    expect(overlaps).toBe(false);
  });

  it("fits outward labels between endpoints across empty rows without hitting other cards", () => {
    for (const row of [3, 4, 5, 8]) {
      for (const height of [16, 36, 60]) {
        for (const reverse of [false, true]) {
          const layout = layoutFrame([
            { type: "card", id: "earlier", col: 1, row: 1, head: "Earlier" },
            { type: "card", id: "a", col: 1, row: 2, head: "A" },
            { type: "card", id: "b", col: 1, row, head: "B" },
            { type: "arrow", from: reverse ? "b.right" : "a.left", to: reverse ? "a.left" : "b.right", label: "Multiline" },
          ], 888, () => [32, 32, 32], () => [{ w: 50, h: height }]);
          const label = layout.arrows[0]!.label!;
          expect(label.y).toBeGreaterThanOrEqual(layout.rects[1]!.y + layout.rects[1]!.h);
          expect(label.y + label.h).toBeLessThanOrEqual(layout.rects[2]!.y);
          expect(layout.width).toBeLessThanOrEqual(888);
          for (const rect of layout.rects.slice(0, 3)) {
            const card = rect!;
            const overlaps = label.x < card.x + card.w && label.x + label.w > card.x
              && label.y < card.y + card.h && label.y + label.h > card.y;
            expect(overlaps).toBe(false);
          }
        }
      }
    }
  });

  it("chooses the clear side of a straight label when an intermediate card occupies the other side", () => {
    const layout = layoutFrame([
      { type: "card", id: "a", col: 2, row: 1, head: "A" },
      { type: "card", id: "middle", col: 2, row: 3, head: "Middle" },
      { type: "card", id: "b", col: 1, row: 5, head: "B" },
      { type: "arrow", from: "a", to: "b", label: "Two\nlines" },
    ], 888, () => [32, 32, 32], () => [{ w: 50, h: 36 }]);
    const label = layout.arrows[0]!.label!;
    expect(label.x + label.w).toBeLessThanOrEqual(layout.rects[1]!.x);
    expect(label.y).toBeGreaterThanOrEqual(layout.rects[0]!.y + layout.rects[0]!.h);
    expect(label.y + label.h).toBeLessThanOrEqual(layout.rects[2]!.y);
    expect(layout.width).toBeLessThanOrEqual(888);
  });

  it("keeps fallback labels near their connectors and clear of other labels", () => {
    for (const heights of [[82, 82], [110, 82]]) {
      for (const shared of [false, true]) {
        const layout = layoutFrame([
          ...[1, 3, 6, 8].map((row, index) => ({ type: "card" as const, id: `c${index}`, col: 1, row, head: "Card" })),
          { type: "arrow", from: "c0", to: "c1", label: "First" },
          { type: "arrow", from: shared ? "c0" : "c2", to: shared ? "c1" : "c3", label: "Second" },
        ], 888, () => [32, 32, 32, 32], () => heights.map(h => ({ w: 50, h })));
        const labels = layout.arrows.map(arrow => arrow.label!);
        for (const [index, label] of labels.entries()) {
          for (const rect of [...layout.rects.slice(0, 4), ...labels.slice(0, index)]) {
            const other = rect!;
            expect(label.x < other.x + other.w && label.x + label.w > other.x
              && label.y < other.y + other.h && label.y + label.h > other.y).toBe(false);
          }
        }
        for (const arrow of layout.arrows) {
          for (const [index, end] of (arrow.leader ?? []).slice(1).entries()) {
            const start = arrow.leader![index]!;
            for (const rect of [...layout.rects.slice(0, 4), ...labels.filter(label => label !== arrow.label)]) {
              const other = rect!;
              expect(Math.max(start.x, end.x) <= other.x || Math.min(start.x, end.x) >= other.x + other.w
                || Math.max(start.y, end.y) <= other.y || Math.min(start.y, end.y) >= other.y + other.h).toBe(true);
            }
          }
        }
        if (!shared) {
          expect(labels[0]!.y + labels[0]!.h).toBeLessThanOrEqual(layout.rects[1]!.y);
          expect(labels[1]!.y).toBeGreaterThanOrEqual(layout.rects[1]!.y + layout.rects[1]!.h);
        }
        expect(layout.width).toBeLessThanOrEqual(888);
      }
    }
  });

  it("connects a displaced label to its own arrow rather than an unrelated arrow", () => {
    for (const reverse of [false, true]) {
      const layout = layoutFrame([
        ...[1, 2, 4, 8].map((row, index) => ({ type: "card" as const, id: `c${index}`, col: 1, row, head: "Card" })),
        { type: "arrow", from: reverse ? "c2" : "c1", to: reverse ? "c1" : "c2", label: "Tall label" },
        { type: "arrow", from: "c2", to: "c3" },
      ], 888, () => [32, 32, 32, 32], () => [{ w: 50, h: 82 }, undefined]);
      const arrow = layout.arrows[0]!;
      const label = arrow.label!;
      const attachment = arrow.leader![0]!, anchor = arrow.leader!.at(-1)!;
      expect(attachment.x).toBeGreaterThanOrEqual(label.x);
      expect(attachment.x).toBeLessThanOrEqual(label.x + label.w);
      expect(attachment.y).toBeGreaterThanOrEqual(label.y);
      expect(attachment.y).toBeLessThanOrEqual(label.y + label.h);
      expect(anchor).toEqual({ x: (arrow.points[0]!.x + arrow.points[1]!.x) / 2, y: (arrow.points[0]!.y + arrow.points[1]!.y) / 2 });
      expect(anchor.y).toBeLessThan(layout.arrows[1]!.points[0]!.y);
      expect(layout.arrows[1]!.leader).toBeUndefined();
      for (const rect of layout.rects.slice(0, 4)) {
        const card = rect!;
        expect(label.x < card.x + card.w && label.x + label.w > card.x
          && label.y < card.y + card.h && label.y + label.h > card.y).toBe(false);
        for (const [index, end] of arrow.leader!.slice(1).entries()) {
          const start = arrow.leader![index]!;
          expect(Math.max(start.x, end.x) <= card.x || Math.min(start.x, end.x) >= card.x + card.w
            || Math.max(start.y, end.y) <= card.y || Math.min(start.y, end.y) >= card.y + card.h).toBe(true);
        }
      }
      expect(layout.width).toBeLessThanOrEqual(888);
    }
  });

  it("routes dense measured labels within the frame layout budget", () => {
    for (const count of [48, 96, 156]) {
      const items: CanvasBlock[] = [1, 2, 4, 8].map((row, index) => ({ type: "card", id: `c${index}`, col: 1, row, head: "Card" }));
      for (let index = 0; index < count; index++) {
        items.push({ type: "arrow", from: index % 2 ? "c2" : "c1", to: index % 2 ? "c3" : "c2", label: "Tall" });
      }
      const before = performance.now();
      const layout = layoutFrame(items, 888, () => [32, 32, 32, 32], () => Array.from({ length: count }, (_, index) => ({ w: 40 + index, h: 82 + index % 13 })));
      expect(performance.now() - before).toBeLessThan(1000);
      const obstacles = [...layout.rects.slice(0, 4), ...layout.arrows.map(arrow => arrow.label)].filter(rect => rect !== undefined);
      expect(layout.arrows.some(arrow => arrow.leader)).toBe(true);
      for (const arrow of layout.arrows) {
        for (const [index, end] of (arrow.leader ?? []).slice(1).entries()) {
          const start = arrow.leader![index]!;
          for (const rect of obstacles) {
            expect(Math.max(start.x, end.x) <= rect.x || Math.min(start.x, end.x) >= rect.x + rect.w
              || Math.max(start.y, end.y) <= rect.y || Math.min(start.y, end.y) >= rect.y + rect.h).toBe(true);
          }
        }
      }
      expect(layout.width).toBeLessThanOrEqual(888);
    }
  });

  it("wraps long labels before six boxed columns run out of width", () => {
    const items: CanvasBlock[] = Array.from({ length: 6 }, (_, index) => [
      { type: "box" as const, col: index + 1, row: 1 },
      { type: "card" as const, id: `c${index}`, head: "Service", col: index + 1, row: 1 },
      ...index > 0 ? [{ type: "arrow" as const, from: `c${index - 1}`, to: `c${index}`, label: "A descriptive connection" }] : [],
    ]).flat();
    let labelWidth = 0;
    const layout = layoutFrame(items, 888, (widths) => {
      expect(widths).toHaveLength(6);
      expect(widths.every((width) => width >= 48)).toBe(true);
      return measure(widths);
    }, (maxWidth) => {
      labelWidth = maxWidth;
      return Array.from({ length: 5 }, () => ({ w: Math.min(140, maxWidth), h: 30 }));
    });
    expect(labelWidth).toBeLessThan(140);
    expect(layout.width).toBeCloseTo(888);
  });

  it("lays out cells, box padding and head, and label gaps", () => {
    const items: CanvasBlock[] = [
      { type: "label", id: "a", text: "A", col: 1, row: 1 },
      { type: "box", id: "g", head: "Region", col: 2, row: 1, rowspan: 2 },
      { type: "card", id: "b", head: "B", col: 2, row: 1 },
      { type: "card", id: "c", head: "C", col: 2, row: 2 },
      { type: "arrow", from: "a", to: "b", label: "sync" },
    ];
    const layout = layoutFrame(items, 888, measure, () => [{ w: 100, h: 16 }]);
    const labelGap = 100 + 2 * lead;
    const column = (888 - 2 * margin - 2 * pad - labelGap) / 2;
    const top = margin + boxHead + pad;
    expect(layout.rects[0]).toEqual({ x: margin, y: top, w: column, h: 40 });
    expect(layout.rects[2]).toEqual({ x: margin + column + labelGap + pad, y: top, w: column, h: 40 });
    expect(layout.rects[3]!.y).toBe(top + 40 + rowGap);
    expect(layout.rects[1]).toEqual({ x: layout.rects[2]!.x - pad, y: margin, w: column + 2 * pad, h: boxHead + pad + 40 + rowGap + 40 + pad });
    expect(layout.rects[4]).toBeUndefined();
    expect(layout.width).toBe(888);
    expect(layout.arrows[0]!.points).toEqual([{ x: margin + column, y: top + 20 }, { x: layout.rects[2]!.x, y: top + 20 }]);
    expect(layout.arrows[0]!.label).toMatchObject({ w: 100, h: 16 });
  });

  it("draws straight, bent, and sided arrows the way slides/v1 does", () => {
    const items: CanvasBlock[] = [
      { type: "card", id: "a", head: "A", col: 1, row: 1, rowspan: 2 },
      { type: "card", id: "b", head: "B", col: 2, row: 1 },
      { type: "card", id: "c", head: "C", col: 2, row: 2 },
      { type: "arrow", from: "a", to: "b" },
      { type: "arrow", from: "b", to: "a" },
      { type: "arrow", from: "a", to: "c", route: "bent" },
      { type: "arrow", from: "c.right", to: "b.right" },
    ];
    const { rects, arrows } = layoutFrame(items, 888, measure, () => []);
    const [a, b, c] = rects as [typeof rects[0] & object, typeof rects[0] & object, typeof rects[0] & object];
    // There and back between the same boxes run side by side inside their overlap, both straight.
    const ys = (index: number) => arrows[index]!.points.map((p) => p.y);
    expect(arrows[0]!.points.map((p) => p.x)).toEqual([a.x + a.w, b.x]);
    expect(ys(0)[0]).toBeCloseTo(b.y + b.h / 3);
    expect(ys(0)[1]).toBe(ys(0)[0]);
    expect(ys(1)[0]).toBeCloseTo(b.y + (b.h * 2) / 3);
    expect(ys(1)[1]).toBe(ys(1)[0]);
    // A bent arrow leaves the side center and bends twice.
    expect(arrows[2]!.points).toHaveLength(4);
    expect(arrows[2]!.points[0]).toEqual({ x: a.x + a.w, y: a.y + a.h / 2 });
    // Same sides draw a U outside both boxes.
    expect(arrows[3]!.points.map((p) => p.x)).toEqual([c.x + c.w, c.x + c.w + lead, c.x + c.w + lead, b.x + b.w]);
  });
});
