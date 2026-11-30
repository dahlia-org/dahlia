// Meeting Canvas surface for the macOS app. Swift validates the `canvas/v1` blocks and sends the changed ones;
// this page only renders. Rendering runs in the WebContent process, so a slow layout never stops the app's main thread.
import { reconcile, type RowContainer } from "./transcript";

type Tone = "accent" | "positive" | "caution" | "critical" | "muted";

export type CanvasBlock = {
  id?: string;
  type: "text" | "label" | "card" | "list" | "stat" | "table" | "code" | "image" | "num" | "row" | "stack" | "grid" | "html"
    | "frame" | "box" | "arrow" | "gantt" | "bars" | "icon";
  text?: string;
  /** A heading, or for an arrow `false` to drop the arrowhead. */
  head?: string | boolean;
  value?: string;
  unit?: string;
  label?: string;
  title?: string;
  html?: string;
  tone?: Tone;
  ordered?: boolean;
  header?: boolean;
  height?: number;
  /** Table rows (cells are text or TableCell) or gantt rows. */
  rows?: unknown[];
  /** Components, list items, card [heading, description] pairs, or bars [name, number] pairs. */
  items?: unknown[];
  /** A grid's column count, or a gantt's column names. */
  cols?: number | string[];
  arrows?: boolean;
  num?: number | string;
  image?: string;
  /** A component's alignment, or a table's alignment per column. */
  align?: "left" | "center" | "right" | ("left" | "center" | "right")[];
  valign?: "top" | "middle" | "bottom";
  dash?: boolean;
  col?: number;
  row?: number;
  colspan?: number;
  rowspan?: number;
  from?: string;
  to?: string;
  route?: "straight" | "bent";
  bold?: boolean;
  mono?: boolean;
  start?: number;
  digits?: number;
  size?: "xsmall" | "small" | "medium" | "large";
  shape?: "ellipse" | "round_rectangle";
  corner?: "round" | "square" | "pill";
  sub?: string;
  widths?: number[];
  first_col?: boolean;
  zebra?: boolean;
  borders?: "rows" | "grid" | "none";
  mono_cols?: number[];
  hot?: number[];
  src?: string;
  alt?: string;
  n?: number | string;
  /** A Lucide icon as `lucide:<name>`: the mark of a card or list, or the name of an `icon`. */
  icon?: string;
  name?: string;
  today?: number;
  max?: number;
  ticks?: boolean;
  horizontal?: boolean;
  tentative?: (number | [number, number])[];
  line?: { values: number[]; unit?: string; label?: string };
  threshold?: { value: number; label?: string };
  series?: string[];
  stack?: boolean;
};

export type TableCell = { text: string; colspan?: number; rowspan?: number; tone?: Tone; align?: string; valign?: string };
export type ListItem = { text?: string; head?: string; num?: number | string; image?: string; icon?: string };
type Mark = { num?: number | string; image?: string; icon?: string };
export type GanttRow = {
  head: string;
  bars?: { from: number; to: number; text?: string; status?: "plan" | "tbd" | "done" | "hot" }[];
  marks?: { at: number; text: string }[];
  note?: string;
};

/** Grid cells a frame item covers, 1-based. */
export type Span = { col: number; row: number; colspan?: number; rowspan?: number };
export type Side = "top" | "right" | "bottom" | "left";
export type Point = { x: number; y: number };
export type Rect = { x: number; y: number; w: number; h: number };
export type Size = { w: number; h: number };
export type FrameLayout = {
  width: number;
  height: number;
  /** One per item; arrows have none. */
  rects: (Rect | undefined)[];
  /** One per arrow, in item order. */
  arrows: { points: Point[]; label?: Rect; leader?: Point[] }[];
};

export type CanvasUpdate = {
  reset?: boolean;
  title: string;
  /** Every top-level block ID in display order. Blocks missing here are removed. */
  order: string[];
  /** Only new or changed top-level blocks. */
  blocks: CanvasBlock[];
};

/**
 * A run of inline text, in slides/v1 markup: `**bold**`, `***emphasis***`, `{32:48}` (larger), `` `code` `` (the
 * backticks dropped), `[name](https://…)`, `<br>`, and `\\*` for a literal symbol. Links are http or https only; any
 * other link stays plain text.
 */
export type Inline = { text: string; bold?: boolean; emphasis?: boolean; big?: boolean; href?: string; br?: boolean };

/** Paragraphs and bullet lists of a text value: lines starting with "- " are bullets. */
export type Paragraph = { bullets: string[] } | { text: string };

export function paragraphs(value: string): Paragraph[] {
  const result: Paragraph[] = [];
  for (const line of value.split("\n")) {
    const bullet = /^\s*- (.*)$/.exec(line)?.[1];
    const last = result.at(-1);
    if (bullet !== undefined) {
      if (last && "bullets" in last) last.bullets.push(bullet);
      else result.push({ bullets: [bullet] });
    } else if (line.trim() !== "") {
      result.push({ text: line });
    }
  }
  return result;
}

export function inline(value: string): Inline[] {
  const result: Inline[] = [];
  const pattern = /\\([\\*`[\]<{}])|\*\*\*(.+?)\*\*\*|\*\*(.+?)\*\*|\{\d+(?:\.\d+)?:(.+?)\}|`([^`]+)`|\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)|<br>/g;
  let index = 0;
  for (const match of value.matchAll(pattern)) {
    if (match.index > index) result.push({ text: value.slice(index, match.index) });
    const [whole, escaped, emphasis, bold, big, code, name = "", href] = match;
    result.push(
      escaped !== undefined ? { text: escaped }
        : emphasis !== undefined ? { text: emphasis, bold: true, emphasis: true }
          : bold !== undefined ? { text: bold, bold: true }
            : big !== undefined ? { text: big, big: true }
              : code !== undefined ? { text: code }
                : whole === "<br>" ? { text: "", br: true }
                  : { text: name, href },
    );
    index = match.index + whole.length;
  }
  if (index < value.length) result.push({ text: value.slice(index) });
  return result;
}

/** The html block's document. Scripts stay off through the iframe sandbox; this policy also blocks every load. */
export function htmlDocument(html: string): string {
  return '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; style-src \'unsafe-inline\'; img-src data:">'
    + "<style>:root{color-scheme:light dark;font:-apple-system-body;font-size:11px}body{margin:8px}</style>" + html;
}

/** Pixel spacing of frames, for 11 px text: gaps between columns and rows, box padding and head, the outer margin, and an arrow's shortest leg. */
export const frameMetrics = { gap: 32, rowGap: 28, pad: 10, boxHead: 16, margin: 8, lead: 14 };

const endCol = (span: Span) => span.col + (span.colspan ?? 1) - 1;
const endRow = (span: Span) => span.row + (span.rowspan ?? 1) - 1;
const contains = (outer: Span, inner: Span) =>
  outer.col <= inner.col && endCol(inner) <= endCol(outer) && outer.row <= inner.row && endRow(inner) <= endRow(outer);
const horizontal = (side: Side) => side === "left" || side === "right";
const normal: Record<Side, Point> = { top: { x: 0, y: -1 }, right: { x: 1, y: 0 }, bottom: { x: 0, y: 1 }, left: { x: -1, y: 0 } };

export function endpoint(value: string): { id: string; side?: Side } {
  const match = /^(.+)\.(top|right|bottom|left)$/.exec(value);
  return match ? { id: match[1]!, side: match[2] as Side } : { id: value };
}

/** Sides chosen from grid cells: apart in columns joins left and right, otherwise top and bottom. */
export function arrowSides(from: Span, to: Span, fromSide?: Side, toSide?: Side): [Side, Side] {
  const apartInRows = endRow(from) < to.row || endRow(to) < from.row;
  const apartInCols = endCol(from) < to.col || endCol(to) < from.col;
  const sides: [Side, Side] = apartInCols || !apartInRows
    ? from.col <= to.col ? ["right", "left"] : ["left", "right"]
    : from.row <= to.row ? ["bottom", "top"] : ["top", "bottom"];
  return [fromSide ?? sides[0], toSide ?? sides[1]];
}

const transpose = (point: Point): Point => ({ x: point.y, y: point.x });
const transposed: Record<Side, Side> = { top: "left", left: "top", bottom: "right", right: "bottom" };

/**
 * An orthogonal line from p1 leaving side s1 to p2 entering side s2. Facing sides join straight or bend twice
 * (`run` is the length of the first leg, for a label); perpendicular sides bend once; sides facing the same way
 * draw a U, `run` further out than the farther end. Outward-facing sides detour above/left of both endpoints'
 * bounds when they overlap, or through the gap between them, leaving and entering through short stubs.
 */
export function route(p1: Point, s1: Side, p2: Point, s2: Side, run = 0, endpoints?: [Rect, Rect]): Point[] {
  const { lead } = frameMetrics;
  const transposedBounds = endpoints?.map(rect => ({ ...transpose(rect), w: rect.h, h: rect.w })) as [Rect, Rect] | undefined;
  if (!horizontal(s1) && !horizontal(s2)) return route(transpose(p1), transposed[s1], transpose(p2), transposed[s2], run, transposedBounds).map(transpose);
  const d1 = normal[s1], d2 = normal[s2];
  if (horizontal(s1) && horizontal(s2)) {
    const distance = d1.x * (p2.x - p1.x);
    if (d1.x === -d2.x && distance > 0) {
      if (p1.y === p2.y) return [p1, p2];
      const x = p1.x + d1.x * Math.max(distance / 2, Math.min(run, distance - lead));
      return [p1, { x, y: p1.y }, { x, y: p2.y }, p2];
    }
    if (d1.x === d2.x) {
      const x = d1.x > 0 ? Math.max(p1.x, p2.x) + lead + run : Math.min(p1.x, p2.x) - lead - run;
      return [p1, { x, y: p1.y }, { x, y: p2.y }, p2];
    }
    const a = { x: p1.x + d1.x * lead, y: p1.y }, b = { x: p2.x + d2.x * lead, y: p2.y };
    const [upper, lower] = endpoints ? [...endpoints].sort((a, b) => a.y - b.y) : [];
    const y = upper && lower && upper.y + upper.h <= lower.y
      ? (upper.y + upper.h + lower.y) / 2
      : (upper?.y ?? Math.min(p1.y, p2.y)) - lead - run;
    return [p1, a, { x: a.x, y }, { x: b.x, y }, b, p2];
  }
  if (horizontal(s1)) {
    if (d1.x * (p2.x - p1.x) > 0 && d2.y * (p1.y - p2.y) > 0) return [p1, { x: p2.x, y: p1.y }, p2];
    const a = { x: p1.x + d1.x * lead, y: p1.y }, b = { x: p2.x, y: p2.y + d2.y * lead };
    return [p1, a, { x: a.x, y: b.y }, b, p2];
  }
  return route(transpose(p1), transposed[s1], transpose(p2), transposed[s2], run, transposedBounds).map(transpose);
}

/** Prefer long horizontal legs, choosing a side that keeps the measured label clear of frame content. */
export function labelRect(points: Point[], size: Size, obstacles: Rect[] = [], available?: number): Rect {
  const segments = points.slice(1).map((end, index) => [points[index]!, end] as const);
  const length = ([a, b]: readonly [Point, Point]) => Math.abs(b.x - a.x) + Math.abs(b.y - a.y);
  segments.sort((a, b) => Number(b[0].y === b[1].y) - Number(a[0].y === a[1].y) || length(b) - length(a));
  const candidates = segments.flatMap(([a, b]): Rect[] => a.y === b.y
    ? [{ x: (a.x + b.x - size.w) / 2, y: a.y - size.h - 2, ...size },
      { x: (a.x + b.x - size.w) / 2, y: a.y + 2, ...size }]
    : [{ x: a.x + 6, y: (a.y + b.y - size.h) / 2, ...size },
      { x: a.x - size.w - 6, y: (a.y + b.y - size.h) / 2, ...size }]);
  for (const label of candidates) {
    if (available !== undefined) label.x = Math.max(frameMetrics.margin, Math.min(available - frameMetrics.margin - label.w, label.x));
  }
  const clear = (label: Rect) => obstacles.every(rect => label.x + label.w <= rect.x || label.x >= rect.x + rect.w
    || label.y + label.h <= rect.y || label.y >= rect.y + rect.h);
  const preferred = candidates[0]!;
  return candidates.find(clear) ?? obstacles.flatMap(rect => [
    { ...preferred, y: rect.y - size.h - 2 },
    { ...preferred, y: rect.y + rect.h + 2 },
  ]).sort((a, b) => Math.abs(a.y - preferred.y) - Math.abs(b.y - preferred.y)).find(clear)!;
}

/** A leader may cross empty space, but never the opaque cards and labels painted over the SVG. */
function leaderRouter(obstacles: Rect[], available: number, terminals: Point[]): (start: Point, end: Point) => Point[] | undefined {
  const crosses = (a: Point, b: Point, rect: Rect) => {
    let enter = 0, exit = 1;
    for (const axis of ["x", "y"] as const) {
      const low = rect[axis], high = low + rect[axis === "x" ? "w" : "h"], delta = b[axis] - a[axis];
      if (delta === 0) {
        if (a[axis] <= low || a[axis] >= high) return false;
      } else {
        const t1 = (low - a[axis]) / delta, t2 = (high - a[axis]) / delta;
        enter = Math.max(enter, Math.min(t1, t2));
        exit = Math.min(exit, Math.max(t1, t2));
      }
    }
    return enter < exit;
  };
  const clear = (a: Point, b: Point) => obstacles.every(rect => !crosses(a, b, rect));
  const tracks = (values: number[]) => [...new Set(values)].sort((a, b) => a - b);
  const xs = tracks([...terminals.map(p => p.x), ...obstacles.flatMap(rect => [rect.x - 2, rect.x + rect.w + 2])
    .filter(x => x >= 0 && x <= available)]);
  const ys = tracks([...terminals.map(p => p.y), ...obstacles.flatMap(rect => [rect.y - 2, rect.y + rect.h + 2])]);
  const lower = (values: number[], value: number) => { const index = values.findIndex(v => v >= value); return index < 0 ? values.length : index; };
  const upper = (values: number[], value: number) => { const index = values.findIndex(v => v > value); return index < 0 ? values.length : index; };
  const count = xs.length * ys.length;
  const blockedHorizontal = new Uint8Array(count), blockedVertical = new Uint8Array(count);
  // Mark intersecting edge ranges once. Vertical edges are column-major so both ranges use fill.
  for (const rect of obstacles) {
    const xFirst = Math.max(0, upper(xs, rect.x) - 1), xLast = lower(xs, rect.x + rect.w);
    const yFirst = Math.max(0, upper(ys, rect.y) - 1), yLast = lower(ys, rect.y + rect.h);
    for (let y = upper(ys, rect.y); y < lower(ys, rect.y + rect.h); y++) {
      blockedHorizontal.fill(1, y * xs.length + xFirst, y * xs.length + xLast);
    }
    for (let x = upper(xs, rect.x); x < lower(xs, rect.x + rect.w); x++) {
      blockedVertical.fill(1, x * ys.length + yFirst, x * ys.length + yLast);
    }
  }
  const neighbors = new Int32Array(count * 4);
  for (let current = 0; current < count; current++) {
    const x = current % xs.length, y = Math.floor(current / xs.length);
    neighbors.set([
      x > 0 && !blockedHorizontal[current - 1] ? current - 1 : -1,
      x + 1 < xs.length && !blockedHorizontal[current] ? current + 1 : -1,
      y > 0 && !blockedVertical[x * ys.length + y - 1] ? current - xs.length : -1,
      y + 1 < ys.length && !blockedVertical[x * ys.length + y] ? current + xs.length : -1,
    ], current * 4);
  }
  const point = (index: number): Point => ({ x: xs[index % xs.length]!, y: ys[Math.floor(index / xs.length)]! });
  const previous = new Int32Array(count), queue = new Int32Array(count);
  return (start, end) => {
    if (clear(start, end)) return [start, end];
    const source = ys.indexOf(start.y) * xs.length + xs.indexOf(start.x);
    const target = ys.indexOf(end.y) * xs.length + xs.indexOf(end.x);
    previous.fill(-1);
    previous[source] = source;
    queue[0] = source;
    let length = 1;
    for (let cursor = 0; cursor < length && previous[target] === -1; cursor++) {
      const current = queue[cursor]!;
      for (let direction = 0; direction < 4; direction++) {
        const next = neighbors[current * 4 + direction]!;
        if (next < 0 || previous[next] !== -1) continue;
        previous[next] = current;
        queue[length++] = next;
      }
    }
    if (previous[target] === -1) return undefined;
    const path = [point(target)];
    for (let current = target; current !== source;) {
      current = previous[current]!;
      path.push(point(current));
    }
    return path.reverse().filter((p, index, all) => {
      const a = all[index - 1], b = all[index + 1];
      return !a || !b || (a.x !== p.x || b.x !== p.x) && (a.y !== p.y || b.y !== p.y);
    });
  };
}

const sidePoint = (rect: Rect, side: Side, t: number): Point => ({
  left: { x: rect.x, y: rect.y + rect.h * t },
  right: { x: rect.x + rect.w, y: rect.y + rect.h * t },
  top: { x: rect.x + rect.w * t, y: rect.y },
  bottom: { x: rect.x + rect.w * t, y: rect.y + rect.h },
})[side];

/**
 * Places a frame in `available` px. Items other than arrows sit on grid cells: columns share the width, each row is as
 * tall as its tallest item, and each box adds padding and its head around the cells it covers. Labeled arrows between
 * neighboring columns or rows widen that gap so the label fits. `heights` measures the items that are neither boxes nor
 * arrows at the given widths, in item order; `measureLabels` measures arrow labels within the available gap width.
 *
 * Arrows follow slides/v1: without sides they are straight (at the middle of the two boxes' overlap, diagonal when they do
 * not overlap) or, with `route: "bent"`, bend at right angles from the side centers, so branches share one point. With a
 * side on both ends they leave and enter those sides at right angles, spread along a side they share.
 */
export function layoutFrame(items: CanvasBlock[], available: number, heights: (widths: number[]) => number[], measureLabels: (maxWidth: number) => (Size | undefined)[]): FrameLayout {
  const { gap, rowGap, pad, boxHead, margin, lead } = frameMetrics;
  const placed = items.filter((item) => item.type !== "arrow") as (CanvasBlock & Span)[];
  const boxes = placed.filter((item) => item.type === "box");
  const cells = placed.filter((item) => item.type !== "box");
  const arrows = items.filter((item) => item.type === "arrow");
  const cols = Math.max(...placed.map(endCol)), rows = Math.max(...placed.map(endRow));
  const track = (count: number, value: number) => Array<number>(count + 2).fill(value);
  const left = track(cols, 0), right = track(cols, 0), top = track(rows, 0), bottom = track(rows, 0);
  const colGaps = track(cols, gap), rowGaps = track(rows, rowGap);
  // Boxes that start (or end) on the same track as `box` and lie inside it, itself included, stack their padding there.
  const stacked = (box: Span, edge: (span: Span) => number, size: (inner: CanvasBlock) => number = () => pad) =>
    boxes.filter((other) => contains(box, other) && edge(other) === edge(box)).reduce((total, inner) => total + size(inner), 0);
  const headed = (inner: CanvasBlock) => pad + (typeof inner.head === "string" ? boxHead : 0);
  for (const box of boxes) {
    left[box.col] = Math.max(left[box.col]!, stacked(box, (s) => s.col));
    right[endCol(box)] = Math.max(right[endCol(box)]!, stacked(box, endCol));
    top[box.row] = Math.max(top[box.row]!, stacked(box, (s) => s.row, headed));
    bottom[endRow(box)] = Math.max(bottom[endRow(box)]!, stacked(box, endRow));
  }
  const spans = new Map<string, CanvasBlock & Span>();
  for (const item of placed) if (item.id) spans.set(item.id, item);
  const resolved = arrows.map((arrow) => {
    const from = endpoint(arrow.from ?? ""), to = endpoint(arrow.to ?? "");
    const a = spans.get(from.id)!, b = spans.get(to.id)!;
    const [s1, s2] = arrowSides(a, b, from.side, to.side);
    const kind = from.side ? "sides" : arrow.route === "bent" ? "bent" : "straight";
    return { from: from.id, to: to.id, a, b, s1, s2, kind };
  });
  // Outward-facing ports need space for their exterior stubs before the cells are measured.
  const outward = resolved.filter(({ a, b, s1, s2, kind }) => {
    if (kind !== "sides" || s1 === s2 || horizontal(s1) !== horizontal(s2)) return false;
    const axis = horizontal(s1) ? "col" : "row";
    return s1 === "left" || s1 === "top" ? a[axis] <= b[axis] : a[axis] >= b[axis];
  });
  const edgeLeft = outward.length ? lead : 0;
  const edgeRight = outward.some(({ s1 }) => horizontal(s1)) ? lead : 0;
  // Reserve room for the cells and lateral detour before measuring labels; long labels wrap.
  const padding = 2 * margin + edgeLeft + edgeRight + left.reduce((sum, value) => sum + value, 0) + right.reduce((sum, value) => sum + value, 0);
  const maxGap = cols > 1 ? Math.max(gap, (available - padding - cols * 48) / (cols - 1)) : available - edgeLeft - edgeRight;
  const labels = measureLabels(Math.max(1, Math.floor(maxGap - 2 * lead)));
  resolved.forEach(({ a, b, s1, s2, kind }, index) => {
    const size = labels[index];
    if (!size) return;
    const [first, second] = horizontal(s1) ? [a, b].sort((x, y) => x.col - y.col) : [a, b].sort((x, y) => x.row - y.row);
    if (horizontal(s1) && horizontal(s2) && endCol(first!) + 1 === second!.col) {
      colGaps[endCol(first!)] = Math.min(maxGap, Math.max(colGaps[endCol(first!)]!, size.w + 2 * lead));
    }
    const [upper, lower] = [a, b].sort((x, y) => x.row - y.row);
    const needsRowGap = endRow(upper!) + 1 === lower!.row && (kind !== "straight" || (!horizontal(s1) && !horizontal(s2)));
    if (needsRowGap) rowGaps[endRow(upper!)] = Math.max(rowGaps[endRow(upper!)]!, 2 * size.h + lead);
  });
  const range = (count: number) => Array.from({ length: count }, (_, index) => index + 1);
  const sum = (values: number[]) => values.reduce((total, value) => total + value, 0);
  const fixed = 2 * margin + edgeLeft + edgeRight + sum(range(cols).map((c) => left[c]! + right[c]!)) + sum(range(cols - 1).map((c) => colGaps[c]!));
  const column = Math.max(1, (available - fixed) / cols);
  const x = track(cols, 0);
  let cursor = margin + edgeLeft;
  for (const c of range(cols)) {
    x[c] = cursor + left[c]!;
    cursor = x[c] + column + right[c]! + (c < cols ? colGaps[c]! : 0);
  }
  const totalWidth = cursor + edgeRight + margin;
  const width = (span: Span) => x[endCol(span)]! + column - x[span.col]!;
  const measured = heights(cells.map(width));
  const rowHeight = track(rows, 0);
  cells.forEach((cell, index) => {
    if ((cell.rowspan ?? 1) === 1) rowHeight[cell.row] = Math.max(rowHeight[cell.row]!, measured[index]!);
  });
  for (const r of range(rows)) if (rowHeight[r] === 0) rowHeight[r] = boxHead;
  // An item spanning rows that is taller than them grows its last row.
  cells.forEach((cell, index) => {
    const spanned = range(endRow(cell) - cell.row + 1).map((offset) => cell.row + offset - 1);
    const total = sum(spanned.map((r) => rowHeight[r]! + (r < endRow(cell) ? bottom[r]! + rowGaps[r]! + top[r + 1]! : 0)));
    if (measured[index]! > total) rowHeight[endRow(cell)] = rowHeight[endRow(cell)]! + measured[index]! - total;
  });
  // An outward detour can use empty intervening rows; add only the label space that is still missing.
  for (const connection of outward) {
    const size = labels[resolved.indexOf(connection)];
    if (!size || !horizontal(connection.s1)) continue;
    const [upper, lower] = [connection.a, connection.b].sort((a, b) => a.row - b.row) as [CanvasBlock & Span, CanvasBlock & Span];
    const first = endRow(upper), last = lower.row;
    if (first >= last || cells.some(cell => cell !== upper && cell !== lower && cell.row < last && endRow(cell) > first)) continue;
    const space = bottom[first]! + top[last]!
      + sum(range(last - first).map(offset => rowGaps[first + offset - 1]!))
      + sum(range(last - first - 1).map(offset => rowHeight[first + offset]! + top[first + offset]! + bottom[first + offset]!))
      - (upper.type === "box" ? stacked(upper, endRow) : 0)
      - (lower.type === "box" ? stacked(lower, span => span.row, headed) : 0);
    rowGaps[first] = rowGaps[first]! + Math.max(0, 2 * size.h + lead - space);
  }
  const y = track(rows, 0);
  cursor = margin;
  for (const r of range(rows)) {
    y[r] = cursor + top[r]!;
    cursor = y[r] + rowHeight[r]! + bottom[r]! + (r < rows ? rowGaps[r]! : 0);
  }
  const area = (span: Span): Rect => ({ x: x[span.col]!, y: y[span.row]!, w: width(span), h: y[endRow(span)]! + rowHeight[endRow(span)]! - y[span.row]! });
  const rectOf = new Map<CanvasBlock, Rect>();
  for (const item of placed) {
    const rect = area(item);
    if (item.type !== "box") {
      rectOf.set(item, rect);
      continue;
    }
    const l = stacked(item, (s) => s.col), t = stacked(item, (s) => s.row, headed);
    rectOf.set(item, { x: rect.x - l, y: rect.y - t, w: rect.w + l + stacked(item, endCol), h: rect.h + t + stacked(item, endRow) });
  }
  const rects = new Map<string, Rect>();
  for (const item of placed) if (item.id) rects.set(item.id, rectOf.get(item)!);

  const ends: [Point, Point][] = resolved.map(({ from, to, s1, s2 }) => [sidePoint(rects.get(from)!, s1, 0.5), sidePoint(rects.get(to)!, s2, 0.5)]);
  // Straight arrows between the same two boxes (there and back) share the overlap of the boxes, side by side.
  const pairs = new Map<string, number[]>();
  resolved.forEach(({ from, to, kind }, index) => {
    if (kind !== "straight") return;
    const key = [from, to].sort().join(" ");
    pairs.set(key, [...pairs.get(key) ?? [], index]);
  });
  for (const list of pairs.values()) {
    list.forEach((index, position) => {
      const { from, to, s1, s2 } = resolved[index]!;
      const ra = rects.get(from)!, rb = rects.get(to)!, t = (position + 1) / (list.length + 1);
      const [start, size] = horizontal(s1) ? ["y", "h"] as const : ["x", "w"] as const;
      const lo = Math.max(ra[start], rb[start]), hi = Math.min(ra[start] + ra[size], rb[start] + rb[size]);
      if (hi <= lo) {
        ends[index] = [sidePoint(ra, s1, t), sidePoint(rb, s2, t)];
        return;
      }
      const at = lo + (hi - lo) * t;
      ends[index] = [{ ...sidePoint(ra, s1, 0), [start]: at }, { ...sidePoint(rb, s2, 0), [start]: at }];
    });
  }
  // Arrows with sides spread along a side they share, ordered by where their other end is, so they do not cross.
  const center = (rect: Rect): Point => ({ x: rect.x + rect.w / 2, y: rect.y + rect.h / 2 });
  const ports = new Map<string, { index: number; end: 0 | 1; other: Point }[]>();
  resolved.forEach(({ from, to, s1, s2, kind }, index) => {
    if (kind !== "sides") return;
    for (const [end, id, side, other] of [[0, from, s1, to], [1, to, s2, from]] as const) {
      const key = `${id}.${side}`;
      ports.set(key, [...ports.get(key) ?? [], { index, end, other: center(rects.get(other)!) }]);
    }
  });
  for (const [key, list] of ports) {
    const { id, side } = endpoint(key) as { id: string; side: Side };
    const along = horizontal(side) ? "y" : "x";
    list.sort((p, q) => p.other[along] - q.other[along] || p.index - q.index);
    list.forEach(({ index, end }, position) => {
      ends[index]![end] = sidePoint(rects.get(id)!, side, (position + 1) / (list.length + 1));
    });
  }
  // A U clears the boxes around its ends, so it does not run through their heads.
  const beyond = (rect: Rect, side: Side) => ({ top: -rect.y, left: -rect.x, bottom: rect.y + rect.h, right: rect.x + rect.w })[side];
  const outside = (id: string, span: Span, side: Side) =>
    Math.max(beyond(rects.get(id)!, side), ...boxes.filter((box) => contains(box, span)).map((box) => beyond(rectOf.get(box)!, side)));
  const obstacles = cells.map(cell => rectOf.get(cell)!);
  const routed = resolved.map(({ from, to, a, b, s1, s2, kind }, index) => {
    const size = labels[index];
    const [p1, p2] = ends[index]!;
    const run = s1 === s2
      ? Math.max(outside(from, a, s1), outside(to, b, s1)) - Math.max(beyond({ ...p1, w: 0, h: 0 }, s1), beyond({ ...p2, w: 0, h: 0 }, s1))
      : size && horizontal(s1) ? size.w + lead : 0;
    const start = rects.get(from)!, end = rects.get(to)!;
    const line = kind === "straight" ? [p1, p2] : route(p1, s1, p2, s2, run, [start, end]);
    const label = size && labelRect(line, size, [...obstacles, start, end], available);
    if (label) obstacles.push(label);
    return { points: line, label };
  });
  const attachments = routed.map(({ points: line, label }) => label && line.slice(1).map((end, index) => {
      const start = line[index]!;
      const anchor = { x: (start.x + end.x) / 2, y: (start.y + end.y) / 2 };
      const attachment = { x: Math.max(label.x, Math.min(label.x + label.w, anchor.x)), y: Math.max(label.y, Math.min(label.y + label.h, anchor.y)) };
      return { anchor, attachment, distance: Math.hypot(anchor.x - attachment.x, anchor.y - attachment.y) };
    }).sort((a, b) => a.distance - b.distance));
  const needsLeader = (list: typeof attachments[number]) => list?.[0] !== undefined && list[0].distance > 8;
  const routeLeader = attachments.some(needsLeader)
    ? leaderRouter(obstacles, available, attachments.flatMap(list => list?.flatMap(({ attachment, anchor }) => [attachment, anchor]) ?? []))
    : undefined;
  const associated = routed.map(({ points: line, label }, index) => {
    let leader: Point[] | undefined;
    if (needsLeader(attachments[index])) {
      for (const { attachment, anchor } of attachments[index]!) {
        leader = routeLeader!(attachment, anchor);
        if (leader) break;
      }
    }
    return { points: line, label, leader };
  });
  // Lines and labels outside the cells (a U around the top row) grow the frame instead of being cut off.
  const extent = associated.flatMap(({ points: line, label }) => [...line, ...label ? [label, { x: label.x + label.w, y: label.y + label.h }] : []]);
  const dx = Math.max(0, margin - Math.min(margin, ...extent.map((p) => p.x)));
  const dy = Math.max(0, margin - Math.min(margin, ...extent.map((p) => p.y)));
  const shift = <T extends Point>(value: T): T => ({ ...value, x: value.x + dx, y: value.y + dy });
  const shifted = associated.map(({ points: line, label, leader }) => ({ points: line.map(shift), label: label && shift(label), leader: leader?.map(shift) }));
  const far = (key: "x" | "y") => Math.max(...shifted.flatMap(({ points: line, label }) => [...line.map((p) => p[key]), label ? label[key] + label[key === "x" ? "w" : "h"] : 0]));
  return {
    width: Math.max(totalWidth + dx, far("x") + margin),
    height: Math.max(cursor + margin + dy, far("y") + margin),
    rects: items.map((item) => { const rect = rectOf.get(item); return rect && shift(rect); }),
    arrows: shifted,
  };
}

function element<K extends keyof HTMLElementTagNameMap>(tag: K, className?: string): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (className) node.className = className;
  return node;
}

function appendInline(parent: HTMLElement, value: string): void {
  for (const run of inline(value)) {
    if (run.href) {
      const link = element("a");
      link.href = run.href;
      link.textContent = run.text;
      parent.append(link);
    } else if (run.br) {
      parent.append(element("br"));
    } else if (run.bold || run.big) {
      const bold = element(run.bold ? "strong" : "span", run.emphasis ? "emphasis" : run.big ? "big" : undefined);
      bold.textContent = run.text;
      parent.append(bold);
    } else {
      parent.append(run.text);
    }
  }
}

function appendText(parent: HTMLElement, value: string): void {
  for (const paragraph of paragraphs(value)) {
    if ("bullets" in paragraph) {
      const list = element("ul");
      for (const bullet of paragraph.bullets) {
        const item = element("li");
        appendInline(item, bullet);
        list.append(item);
      }
      parent.append(list);
    } else {
      const line = element("p");
      appendInline(line, paragraph.text);
      parent.append(line);
    }
  }
}

function heading(parent: HTMLElement, value: string | boolean | undefined): void {
  if (typeof value !== "string") return;
  const head = element("div", "head");
  appendInline(head, value);
  parent.append(head);
}

/** Lays a rendered frame out, once the block is in the page and can be measured. The page's width never changes. */
const frameLayouts = new WeakMap<HTMLElement, () => void>();

function svg<K extends keyof SVGElementTagNameMap>(tag: K, attributes: Record<string, string>): SVGElementTagNameMap[K] {
  const node = document.createElementNS("http://www.w3.org/2000/svg", tag);
  for (const [name, value] of Object.entries(attributes)) node.setAttribute(name, value);
  return node;
}

const classes = (base: string, part: { tone?: Tone; dash?: boolean }) => `${base}${part.tone ? ` tone-${part.tone}` : ""}${part.dash ? " dash" : ""}`;

function place(node: HTMLElement, rect: Rect): void {
  Object.assign(node.style, { left: `${rect.x}px`, top: `${rect.y}px`, width: `${rect.w}px`, height: `${rect.h}px` });
}

/** A filled arrowhead whose tip is the last point, pointing along the last segment. */
function arrowhead(tip: Point, from: Point): string {
  const length = Math.hypot(tip.x - from.x, tip.y - from.y) || 1;
  const dx = (tip.x - from.x) / length, dy = (tip.y - from.y) / length;
  const base = { x: tip.x - dx * 7, y: tip.y - dy * 7 };
  return [tip, { x: base.x - dy * 3.5, y: base.y + dx * 3.5 }, { x: base.x + dy * 3.5, y: base.y - dx * 3.5 }]
    .map((point) => `${point.x},${point.y}`).join(" ");
}

function arrowParts(points: Point[], arrow: CanvasBlock): SVGElement[] {
  const parts: SVGElement[] = [svg("polyline", { class: classes("edge", arrow), points: points.map((p) => `${p.x},${p.y}`).join(" ") })];
  if (arrow.head !== false) parts.push(svg("polygon", { class: classes("tip", arrow), points: arrowhead(points.at(-1)!, points.at(-2)!) }));
  return parts;
}

function renderFrame(node: HTMLElement, items: CanvasBlock[]): void {
  const stage = element("div", "stage");
  const lines = svg("svg", { class: "lines" });
  const elements = items.map((item) => item.type === "arrow" ? undefined : renderBlock(item));
  const arrows = items.filter((item) => item.type === "arrow");
  const labels = arrows.map((arrow) => {
    if (arrow.label === undefined) return undefined;
    const label = element("div", classes("arrow-label", arrow));
    appendInline(label, arrow.label);
    return label;
  });
  const boxes = elements.filter((entry, index) => entry && items[index]!.type === "box");
  const cells = elements.filter((entry, index) => entry && items[index]!.type !== "box") as HTMLElement[];
  // Boxes under the lines, the other items over them, labels on top.
  stage.append(...boxes as HTMLElement[], lines, ...cells, ...labels.filter((label) => label !== undefined));
  node.append(stage);
  frameLayouts.set(node, () => {
    // Measured at the stage's left edge, so a label near the right edge does not wrap early.
    labels.forEach((label) => label && Object.assign(label.style, { left: "0", top: "0", width: "", height: "" }));
    const layout = layoutFrame(items, node.clientWidth, (widths) => {
      cells.forEach((cell, index) => Object.assign(cell.style, { width: `${widths[index]}px`, height: "" }));
      return cells.map((cell) => cell.offsetHeight);
    }, (maxWidth) => labels.map((label) => {
      if (!label) return undefined;
      label.style.maxWidth = `${Math.min(140, maxWidth)}px`;
      // Rounded up: offsetWidth rounds down, and a label set to that width wraps its last character.
      return { w: Math.ceil(label.getBoundingClientRect().width), h: Math.ceil(label.getBoundingClientRect().height) };
    }));
    Object.assign(stage.style, { width: `${layout.width}px`, height: `${layout.height}px` });
    layout.rects.forEach((rect, index) => rect && place(elements[index]!, rect));
    lines.setAttribute("width", String(layout.width));
    lines.setAttribute("height", String(layout.height));
    lines.replaceChildren(...layout.arrows.flatMap(({ points, label, leader }, index) => {
      if (label) place(labels[index]!, label);
      const arrow = arrows[index]!;
      return [
        ...arrowParts(points, arrow),
        ...leader ? [
          svg("polyline", { class: classes("edge label-leader", arrow), style: "stroke-width:0.75;stroke-dasharray:2 2", points: leader.map(p => `${p.x},${p.y}`).join(" ") }),
          svg("circle", { class: classes("tip label-leader-anchor", arrow), cx: String(leader.at(-1)!.x), cy: String(leader.at(-1)!.y), r: "1.5" }),
        ] : [],
      ];
    }));
  });
  // Data images decode after the first measurement; both standalone images and marks belong to this frame.
  for (const image of stage.querySelectorAll("img")) {
    const relayout = () => { if (node.isConnected) frameLayouts.get(node)?.(); };
    image.addEventListener("load", relayout, { once: true });
    image.addEventListener("error", relayout, { once: true });
  }
}

/** `lucide:cloud-upload` → `CloudUpload`, the key of Lucide's icon data (loaded by canvas-icons.global.js). */
export function lucideKey(icon: string): string {
  return icon.replace(/^lucide:/, "").split("-").map((part) => part.charAt(0).toUpperCase() + part.slice(1)).join("");
}

/** A Lucide icon as an inline SVG in the current text color (the tone). Swift validates the name. */
function iconElement(icon: string, className?: string): SVGSVGElement {
  const node = svg("svg", { viewBox: "0 0 24 24", "aria-hidden": "true", ...className ? { class: className } : {} });
  const data = (globalThis as unknown as { dahliaCanvasIcons?: Record<string, [string, Record<string, string | number>][]> })
    .dahliaCanvasIcons?.[lucideKey(icon)] ?? [];
  for (const [tag, attributes] of data) {
    node.append(svg(tag as keyof SVGElementTagNameMap, Object.fromEntries(Object.entries(attributes).map(([key, value]) => [key, String(value)]))));
  }
  return node;
}

/** A mark: a number in a circle (or a rounded tag), a Lucide icon, or an image (a data: URL). */
function mark(sign: Mark, block: CanvasBlock = { type: "num" }): Element | undefined {
  const size = `size-${block.size ?? "medium"}`;
  if (sign.num !== undefined) {
    const num = element("span", `mark num ${size}${block.shape === "round_rectangle" ? " tag" : ""}`);
    num.textContent = typeof sign.num === "number" && block.digits ? String(sign.num).padStart(block.digits, "0") : String(sign.num);
    return num;
  }
  if (sign.icon !== undefined) return iconElement(sign.icon, `mark ${size}`);
  if (sign.image === undefined) return undefined;
  const image = element("img", `mark ${size}`);
  image.src = sign.image;
  image.alt = "";
  return image;
}

/** Grid positions of table cells, merged as in HTML: a row skips the columns a rowspan above covers. */
export function tableColumns(rows: unknown[][]): number[][] {
  const covered = new Map<number, Set<number>>();
  return rows.map((row, r) => {
    let column = 0;
    return row.map((cell) => {
      while (covered.get(r)?.has(column)) column += 1;
      const span = typeof cell === "object" && cell ? cell as TableCell : { text: "" };
      for (let down = 1; down < (span.rowspan ?? 1); down += 1) {
        const set = covered.get(r + down) ?? new Set<number>();
        for (let c = column; c < column + (span.colspan ?? 1); c += 1) set.add(c);
        covered.set(r + down, set);
      }
      const at = column;
      column += span.colspan ?? 1;
      return at;
    });
  });
}

function renderTable(node: HTMLElement, block: CanvasBlock): void {
  const rows = (block.rows ?? []) as unknown[][];
  const headers = block.header === false ? 0 : typeof block.header === "number" ? block.header : 1;
  const aligns = Array.isArray(block.align) ? block.align : [];
  const table = element("table", `borders-${block.borders ?? "rows"}${block.zebra ? " zebra" : ""}`);
  if (block.valign) table.style.setProperty("--valign", block.valign);
  if (block.widths) {
    const total = block.widths.reduce((sum, width) => sum + width, 0);
    const group = element("colgroup");
    for (const width of block.widths) {
      const col = element("col");
      col.style.width = `${(width / total) * 100}%`;
      group.append(col);
    }
    table.append(group);
  }
  const positions = tableColumns(rows);
  rows.forEach((row, r) => {
    const line = element("tr");
    row.forEach((value, c) => {
      const cell = typeof value === "string" ? { text: value } : value as TableCell;
      const column = positions[r]![c]!;
      const entry = element(r < headers || (block.first_col && column === 0) ? "th" : "td", classes("", cell).trim() || undefined);
      if (cell.colspan) entry.colSpan = cell.colspan;
      if (cell.rowspan) entry.rowSpan = cell.rowspan;
      const align = cell.align ?? aligns[column];
      if (align) entry.style.textAlign = align;
      if (cell.valign) entry.style.verticalAlign = cell.valign;
      if (block.mono_cols?.includes(column + 1)) entry.classList.add("mono");
      appendCell(entry, cell.text);
      line.append(entry);
    });
    table.append(line);
  });
  node.append(table);
}

/** A cell of only `- ` lines is a bullet list, as in slides/v1. */
function appendCell(parent: HTMLElement, value: string): void {
  if (value.split("\n").every((line) => line.startsWith("- "))) appendText(parent, value);
  else value.split("\n").forEach((line, index) => {
    if (index > 0) parent.append(element("br"));
    appendInline(parent, line);
  });
}

/** Lanes for bars in one gantt row: a bar goes to the first lane where it does not overlap an earlier bar. */
export function ganttLanes(bars: { from: number; to: number }[]): number[] {
  const ends: number[] = [];
  return bars.map((bar) => {
    let lane = ends.findIndex((end) => end < bar.from);
    if (lane < 0) lane = ends.length;
    ends[lane] = bar.to;
    return lane;
  });
}

function renderGantt(node: HTMLElement, block: CanvasBlock): void {
  const cols = block.cols as string[], rows = block.rows as GanttRow[], count = cols.length;
  const notes = rows.some((row) => row.note !== undefined);
  const grid = element("div", "gantt-grid");
  grid.style.gridTemplateColumns = `minmax(0, max-content) repeat(${count}, minmax(0, 1fr))${notes ? " minmax(0, max-content)" : ""}`;
  grid.style.setProperty("--months", String(count));
  const at = (position: number) => `${((position - 1) / count) * 100}%`;
  // Every cell is placed explicitly: the today line overlaps the month columns, and auto placement would move cells around it.
  const cell = (entry: HTMLElement, row: number, column: string) => {
    Object.assign(entry.style, { gridRow: String(row), gridColumn: column });
    grid.append(entry);
  };
  cols.forEach((name, index) => {
    const head = element("div", "g-col");
    head.textContent = name;
    cell(head, 1, String(index + 2));
  });
  rows.forEach((row, index) => {
    const head = element("div", "g-head");
    appendInline(head, row.head);
    const track = element("div", "g-track");
    const bars = row.bars ?? [];
    const lanes = ganttLanes(bars);
    const barLanes = bars.length ? Math.max(...lanes) + 1 : 0;
    bars.forEach((bar, position) => {
      const entry = element("div", `g-bar status-${bar.status ?? "plan"}`);
      Object.assign(entry.style, { left: `calc(${at(bar.from)} + 2px)`, width: `calc(${((bar.to - bar.from + 1) / count) * 100}% - 4px)` });
      entry.style.setProperty("--lane", String(lanes[position]));
      (bar.text ?? "").split("\n").forEach((line, part) => {
        if (part > 0) entry.append(element("br"));
        entry.append(line);
      });
      track.append(entry);
    });
    // shortcut: milestones share one lane below the bars; close ones can overlap. Spread them when that shows up.
    for (const milestone of row.marks ?? []) {
      const entry = element("div", `g-mark${milestone.at > count * 0.75 + 1 ? " flip" : ""}`);
      entry.style.left = at(milestone.at);
      entry.style.setProperty("--lane", String(barLanes));
      entry.textContent = milestone.text;
      track.append(entry);
    }
    track.style.setProperty("--lanes", String(Math.max(1, barLanes + (row.marks?.length ? 1 : 0))));
    cell(head, index + 2, "1");
    cell(track, index + 2, `2 / span ${count}`);
    if (notes) {
      const note = element("div", "g-note");
      if (row.note) appendInline(note, row.note);
      cell(note, index + 2, String(count + 2));
    }
  });
  if (block.today !== undefined) {
    const today = element("div", "g-today");
    Object.assign(today.style, { gridColumn: `2 / span ${count}`, gridRow: `2 / span ${rows.length}` });
    const line = element("i");
    line.style.left = at(block.today);
    today.append(line);
    grid.append(today);
  }
  node.append(grid);
}

/** Axis numbers at a round step from 0: up to `max` when given (ending on it when the step divides it), else to the first step at or above `top`. */
export function barTicks(top: number, max?: number): number[] {
  const limit = max ?? top;
  if (limit <= 0) return [0];
  const magnitude = 10 ** Math.floor(Math.log10(limit / 5));
  const steps = [0.1, 0.2, 0.25, 0.5, 1, 2, 2.5, 5, 10].map((factor) => factor * magnitude);
  // With max, a round step that divides it (2 to 8 steps, closest to 5) ends the axis on max.
  const dividing = max === undefined ? [] : steps.filter((candidate) => {
    const count = max / candidate;
    return Math.abs(count - Math.round(count)) < 1e-9 && count >= 2 && count <= 8;
  });
  const step = dividing.sort((a, b) => Math.abs(max! / a - 5) - Math.abs(max! / b - 5))[0]
    ?? steps.find((candidate) => candidate >= magnitude && limit / candidate <= 5) ?? 10 * magnitude;
  const end = max === undefined ? Math.ceil(top / step - 1e-9) * step : Math.floor(max / step + 1e-9) * step;
  return Array.from({ length: Math.round(end / step) + 1 }, (_, index) => Number((index * step).toPrecision(12)));
}

/** Formats bar numbers with the decimal places of the value that has the most, unless that is float noise (7 or more). */
export function barFormat(values: number[]): (value: number) => string {
  const places = Math.max(0, ...values.map((value) => String(value).split(".")[1]?.length ?? 0));
  const scientific = values.some((value) => /e/i.test(String(value)));
  return (value) => scientific || places >= 7 ? String(value) : value.toFixed(places);
}

function renderBars(node: HTMLElement, block: CanvasBlock): void {
  const items = block.items as [string, number | number[]][];
  const series = block.series ?? [];
  const values = items.map(([, value]) => Array.isArray(value) ? value : [value]);
  const totals = values.map((list) => block.stack ? list.reduce((sum, value) => sum + value, 0) : Math.max(...list));
  const top = Math.max(...totals, block.threshold?.value ?? 0);
  const ticks = block.ticks ? barTicks(top, block.max) : undefined;
  const scale = (block.max ?? ticks?.at(-1) ?? top) || 1;
  const format = barFormat([...values.flat(), ...block.stack ? totals : [], ...block.threshold ? [block.threshold.value] : []]);
  const unit = series.length ? "" : block.unit ?? "";
  const percent = (value: number) => `${(value / scale) * 100}%`;
  const tentative = (bar: number, part?: number) => (block.tentative ?? []).some((mark) =>
    Array.isArray(mark) ? mark[0] === bar && mark[1] === part : mark === bar);
  node.classList.add(block.horizontal ? "horizontal" : "vertical");
  if (block.hot?.length && !block.line) node.classList.add("has-hot");
  if (block.label) {
    const label = element("div", "bars-label");
    appendInline(label, block.label);
    node.append(label);
  }
  if (series.length) {
    const legend = element("div", "legend");
    series.forEach((name, index) => {
      const key = element("span", `key s${index + 1}`);
      key.textContent = name;
      legend.append(key);
    });
    if (block.unit) {
      const note = element("span", "unit");
      note.textContent = `単位: ${block.unit}`;
      legend.append(note);
    }
    node.append(legend);
  }
  const number = (value: number, className: string) => {
    const entry = element("span", className);
    entry.textContent = `${format(value)}${unit}`;
    return entry;
  };
  const bar = (value: number, index: number, part?: number) => {
    const entry = element("div", `bar${series.length ? ` s${(part ?? 0) + 1}` : ""}${tentative(index + 1, series.length ? (part ?? 0) + 1 : undefined) || (series.length && tentative(index + 1)) ? " tentative" : ""}`);
    entry.style.setProperty(block.horizontal ? "width" : "height", percent(value));
    return entry;
  };
  const axis = () => {
    const scale = element("div", "axis");
    for (const tick of ticks ?? []) {
      const label = element("span");
      label.textContent = String(tick);
      label.style.setProperty(block.horizontal ? "left" : "bottom", percent(tick));
      scale.append(label);
    }
    return scale;
  };
  const threshold = () => {
    const line = element("div", "threshold");
    line.style.setProperty(block.horizontal ? "left" : "bottom", percent(block.threshold!.value));
    const tag = element("span");
    tag.textContent = `${block.threshold!.label ? `${block.threshold!.label} ` : ""}${format(block.threshold!.value)}${unit}`;
    line.append(tag);
    return line;
  };
  const groups = items.map((_, index) => {
    const group = element("div", `group${block.hot?.includes(index + 1) ? " hot" : ""}`);
    const list = values[index]!;
    if (block.stack) {
      const pile = element("div", "pile");
      pile.style.height = percent(totals[index]!);
      list.forEach((value, part) => {
        const segment = bar(value, index, part);
        segment.style.height = `${(value / (totals[index] || 1)) * 100}%`;
        // A segment too thin for its number leaves the number out, as in slides/v1.
        if (value / scale >= 0.08) segment.append(number(value, "inside"));
        pile.append(segment);
      });
      pile.append(number(totals[index]!, "value"));
      group.append(pile);
    } else {
      list.forEach((value, part) => {
        const entry = bar(value, index, series.length ? part : undefined);
        entry.append(number(value, "value"));
        group.append(entry);
      });
    }
    return group;
  });
  const names = items.map(([name], index) => {
    const label = element("div", `name${block.hot?.includes(index + 1) ? " hot" : ""}`);
    appendInline(label, name);
    return label;
  });
  if (block.horizontal) {
    // One grid: names in the first column, bars in the second, then the axis under the bars.
    const chart = element("div", "chart");
    // Placed explicitly, because the threshold overlay spans the bar column and auto placement would move bars around it.
    names.forEach((name, index) => {
      name.style.gridArea = `${index + 1} / 1`;
      groups[index]!.style.gridArea = `${index + 1} / 2`;
      chart.append(name, groups[index]!);
    });
    if (block.threshold) {
      const overlay = element("div", "overlay");
      overlay.style.gridRow = `1 / span ${items.length}`;
      overlay.append(threshold());
      chart.append(overlay);
    }
    if (ticks) {
      const scale = axis();
      scale.style.gridArea = `${items.length + 1} / 2`;
      chart.append(scale);
    }
    node.append(chart);
    return;
  }
  if (ticks) node.classList.add("has-axis");
  // The threshold's tag sits outside the bars, to the right of its line.
  if (block.threshold) node.classList.add("has-threshold");
  if (block.line) node.append(renderBarLine(block.line, items.length, block.tentative ?? []));
  const plot = element("div", "plot");
  if (ticks) plot.append(axis());
  const columns = element("div", "columns");
  columns.append(...groups);
  if (block.threshold) columns.append(threshold());
  plot.append(columns);
  const row = element("div", "names");
  row.append(...names);
  node.append(plot, row);
}

/** A line on its own scale in a band above vertical bars: lowest number at the bottom, highest at the top. */
function renderBarLine(line: NonNullable<CanvasBlock["line"]>, count: number, tentative: (number | [number, number])[]): HTMLElement {
  const band = element("div", "line-band");
  if (line.label) {
    const label = element("div", "line-label");
    appendInline(label, line.label);
    band.append(label);
  }
  const low = Math.min(...line.values), high = Math.max(...line.values);
  const height = (value: number) => high === low ? 50 : ((value - low) / (high - low)) * 100;
  const format = barFormat(line.values);
  const area = element("div", "line-area");
  const path = svg("svg", { class: "lines", viewBox: `0 0 ${count} 100`, preserveAspectRatio: "none" });
  const open = (index: number) => tentative.includes(index + 1);
  line.values.forEach((value, index) => {
    const x = `${((index + 0.5) / count) * 100}%`;
    if (index > 0) {
      path.append(svg("line", {
        class: `edge${open(index) ? " dash" : ""}`, "vector-effect": "non-scaling-stroke",
        x1: String(index - 0.5), y1: String(100 - height(line.values[index - 1]!)), x2: String(index + 0.5), y2: String(100 - height(value)),
      }));
    }
    const dot = element("span", `dot${open(index) ? " open" : ""}`);
    Object.assign(dot.style, { left: x, bottom: `${height(value)}%` });
    const label = element("span", "dot-value");
    label.textContent = `${format(value)}${line.unit ?? ""}`;
    dot.append(label);
    area.append(dot);
  });
  area.prepend(path);
  band.append(area);
  return band;
}

export function renderBlock(block: CanvasBlock): HTMLElement {
  const node = element("div", classes(`block ${block.type}`, block));
  if (typeof block.align === "string") node.classList.add(`align-${block.align}`);
  if (block.valign && block.type !== "table") node.classList.add(`valign-${block.valign}`);
  if (block.bold !== undefined) node.classList.add(block.bold ? "bold" : "regular");
  if (block.mono) node.classList.add("mono");
  if (block.corner) node.classList.add(`corner-${block.corner}`);
  switch (block.type) {
    case "text":
      appendText(node, block.text ?? "");
      break;
    case "label":
      appendInline(node, block.text ?? "");
      break;
    case "card": {
      const sign = mark(block, block);
      const body = sign ? element("div", "body") : node;
      heading(body, block.head);
      if (block.text !== undefined) appendText(body, block.text);
      if (block.items) {
        const pairs = element("dl", "pairs");
        for (const [head, text] of block.items as [string, string][]) {
          const term = element("dt");
          appendInline(term, head);
          const description = element("dd");
          appendInline(description, text);
          pairs.append(term, description);
        }
        body.append(pairs);
      }
      if (sign) {
        node.append(sign, body);
        node.classList.add("marked");
      }
      break;
    }
    case "box":
      heading(node, block.head);
      break;
    case "list": {
      // Items without their own mark are numbered in item order from `start`.
      const list = element("ol", "marks");
      (block.items ?? []).forEach((value, index) => {
        const item: ListItem = typeof value === "string" ? { text: value } : value as ListItem;
        const entry = element("li");
        const body = element("div", "body");
        heading(body, item.head);
        if (item.text !== undefined) {
          const text = element("div", item.head !== undefined ? "sub" : undefined);
          appendInline(text, item.text);
          body.append(text);
        }
        // An item's own mark wins over the list's icon, which wins over the number.
        const own = item.num !== undefined || item.image !== undefined || item.icon !== undefined;
        entry.append(mark(own ? item : block.icon !== undefined ? { icon: block.icon } : { num: (block.start ?? 1) + index }, block)!, body);
        list.append(entry);
      });
      node.append(list);
      break;
    }
    case "num":
      node.append(mark({ num: block.n }, block)!);
      break;
    case "icon":
      node.append(iconElement(block.name ?? ""));
      break;
    case "image": {
      const image = element("img");
      image.src = block.src ?? "";
      image.alt = block.alt ?? "";
      node.append(image);
      break;
    }
    case "stat": {
      const value = element("div", "value");
      value.textContent = block.value ?? "";
      if (block.unit) {
        const unit = element("span", "unit");
        unit.textContent = block.unit;
        value.append(unit);
      }
      node.append(value);
      if (block.label) {
        const label = element("div", "caption");
        appendInline(label, block.label);
        node.append(label);
      }
      if (block.sub) {
        const sub = element("div", "sub");
        appendInline(sub, block.sub);
        node.append(sub);
      }
      break;
    }
    case "table":
      renderTable(node, block);
      break;
    case "code": {
      // With a title it is a terminal window: lines starting with "$ " are commands, the rest output.
      if (block.title !== undefined) {
        const bar = element("div", "titlebar");
        bar.textContent = block.title;
        node.append(bar);
        node.classList.add("terminal");
      }
      const code = element("pre");
      (block.text ?? "").split("\n").forEach((text, index) => {
        const line = element("span", block.hot?.includes(index + 1) ? "hot" : block.title !== undefined && text.startsWith("$ ") ? "command" : undefined);
        line.textContent = `${text}\n`;
        code.append(line);
      });
      node.append(code);
      break;
    }
    case "gantt":
      renderGantt(node, block);
      break;
    case "bars":
      renderBars(node, block);
      break;
    case "row":
    case "grid":
    case "stack":
      if (block.type === "grid") node.style.setProperty("--cols", String(block.cols ?? 2));
      (block.items as CanvasBlock[] | undefined ?? []).forEach((item, index) => {
        // `arrows` joins each pair of neighbors in a row with an arrow at their vertical middle.
        if (block.arrows && index > 0) {
          const arrow = svg("svg", { class: "lines", width: "20", height: "8" });
          arrow.append(...arrowParts([{ x: 0, y: 4 }, { x: 20, y: 4 }], { type: "arrow" }));
          const joint = element("div", "joint");
          joint.append(arrow);
          node.append(joint);
        }
        const child = renderBlock(item);
        if (block.widths?.[index]) child.style.flex = `${block.widths[index]} 1 0`;
        node.append(child);
      });
      break;
    case "html": {
      const frame = element("iframe");
      // No allow-scripts: nothing in the block runs. Same origin only lets this page size and inspect it.
      frame.setAttribute("sandbox", "allow-same-origin");
      frame.setAttribute("referrerpolicy", "no-referrer");
      frame.style.height = `${block.height ?? 320}px`;
      frame.srcdoc = htmlDocument(block.html ?? "");
      node.append(frame);
      break;
    }
    case "frame":
      renderFrame(node, block.items as CanvasBlock[] | undefined ?? []);
      break;
    case "arrow":
      break;
  }
  return node;
}

function post(message: { type: "ready" }): void {
  (window as unknown as { webkit?: { messageHandlers?: { canvas?: { postMessage(value: unknown): void } } } })
    .webkit?.messageHandlers?.canvas?.postMessage(message);
}

export function install(root: HTMLElement, title: HTMLElement): void {
  const nodes = new Map<string, HTMLElement>();
  const container: RowContainer<HTMLElement> = {
    get firstChild() { return root.firstElementChild as HTMLElement | null; },
    nextSibling: (node) => node.nextElementSibling as HTMLElement | null,
    insertBefore: (node, before) => { root.insertBefore(node, before); },
    remove: (node) => { node.remove(); },
  };
  (window as unknown as { dahliaCanvas: { apply(update: CanvasUpdate): void } }).dahliaCanvas = {
    apply(update) {
      if (update.reset) {
        root.replaceChildren();
        nodes.clear();
      }
      title.textContent = update.title;
      title.hidden = update.title === "";
      for (const block of update.blocks) {
        const id = block.id ?? "";
        const replacement = renderBlock(block);
        replacement.dataset.blockId = id;
        // A changed block is rebuilt in place, so the blocks around it and the scroll position stay put.
        nodes.get(id)?.replaceWith(replacement);
        nodes.set(id, replacement);
      }
      reconcile(container, nodes, update.order);
      for (const block of update.blocks) frameLayouts.get(nodes.get(block.id ?? "")!)?.();
    },
  };
  // The page's width is fixed, but the app zooms the page to the view, and text measures slightly differently at each
  // zoom. Frames hold measured sizes, so they are laid out again when the zoom (the viewport) changes.
  window.addEventListener("resize", () => {
    for (const node of nodes.values()) frameLayouts.get(node)?.();
  });
  post({ type: "ready" });
}

if (typeof document !== "undefined") {
  const root = document.getElementById("blocks");
  const title = document.getElementById("title");
  if (root && title) install(root, title);
}
