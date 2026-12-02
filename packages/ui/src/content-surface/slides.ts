// Slides surface for the macOS app: one desk-tools `slides/v1` page at a time, 960 × 540 px (13.333 × 7.5 in at 72 px
// per in). Swift validates the pages and sends the changed ones; this page only renders and pages through them.
// The layout follows desk-tools' build_slides.py approximately; the deck built in Google Slides is laid out by desk-tools.
import { frameMetrics, lucideKey, paragraphs, renderBlock as renderCanvasBlock, route, tableColumns, type CanvasBlock, type Point, type Rect, type Side } from "./canvas";

/** One in of a slide, in CSS px. */
export const IN = 72;

// Page geometry from desk-tools build_slides.py (in).
const X = 0.6, W = 12.13, Y_KICK = 0.4, Y_TITLE = 0.62, Y_LEAD = 1.2, Y_BODY = 1.78, Y_BODY_NOLEAD = 1.62;
const BAND_BOTTOM = 6.6, Y_SRC = 6.68, Y_FOOT = 7.08, RADIUS = 0.1;

// desk-tools' built-in slide themes (skills/build-slides/themes/*.json at desk-tools commit 8e99259). `navy` is the
// default (build_slides.py default_theme). Colors a theme leaves out fall back to build_slides.py's fixed values.
const fixed = { WHITE: "FFFFFF", TEXT: "303F47", RULE: "DCE0E2", RED_SOFT: "FFECE8", STAGE_TEXT: "0B2026", DECOR: "6B8089", PUBLIC_PREVIEW: "99DDC7" };
export const themes: Record<string, Record<string, string>> = {
  navy: {
    NAVY: "1B3139", BG: "F9F7F4", RED_ON_NAVY: "FF5F46", PANEL: "EEEDE9", NAVY_BLOCK: "303F47", GA: "00A972", RED_TEXT: "CC2B17",
    PREVIEW: "FFAB00", SUB: "5A6F77", OSS: "2272B4", RED: "FF3621",
  },
  blue: {
    NAVY: "0C559B", BG: "FFFFFF", RED_ON_NAVY: "FFBB6F", PANEL: "EEF6FC", NAVY_BLOCK: "0063B2", GA: "00A972", RED_TEXT: "C53A00",
    PREVIEW: "FFAB00", SUB: "666666", OSS: "2272B4", RED: "E46F00", TEXT: "434343", HEAD: "0C559B", RULE: "D8DFE7", RED_SOFT: "FFECCC",
    STAGE_TEXT: "222222", DECOR: "77A8DD",
  },
  white: {
    NAVY: "191918", BG: "FFFFFF", RED_ON_NAVY: "F28B82", PANEL: "F6F5F4", NAVY_BLOCK: "31302E", GA: "00A972", RED_TEXT: "B5332E",
    PREVIEW: "FFAB00", SUB: "615D59", OSS: "2272B4", RED: "D44C47", TEXT: "31302E", RULE: "DFDCD9", RED_SOFT: "FDEBEC",
    STAGE_TEXT: "191918", DECOR: "787470",
  },
};

/** Every color role of a theme as `#rrggbb`; unknown or missing theme names use `navy`. */
export function palette(theme: string | null | undefined): Record<string, string> {
  const colors: Record<string, string> = { ...fixed, ...themes[theme ?? ""] ?? themes.navy };
  colors.HEAD ??= colors.NAVY!;
  colors.CARD ??= fixed.WHITE;
  colors.SUB_ON_NAVY ??= colors.RULE!;
  colors.ON_RED ??= fixed.WHITE;
  return Object.fromEntries(Object.entries(colors).map(([name, value]) => [name, `#${value}`]));
}

/** Fills on which text turns white, with their emphasis color (build_slides.py ON_FILL). */
const onFill: Record<string, [string, string]> = {
  NAVY: ["WHITE", "RED_ON_NAVY"], NAVY_BLOCK: ["WHITE", "RED_ON_NAVY"], RED: ["ON_RED", "ON_RED"], OSS: ["WHITE", "WHITE"],
};

type Cell = string | { text?: string; colspan?: number; rowspan?: number; fill?: string; color?: string; align?: string; valign?: string };
type Item = string | { head?: string; text?: string; num?: number | string; icon?: string; image?: string };

/** A slides/v1 component or page, as Swift validated it. */
export type SlideNode = {
  type?: string;
  id?: string;
  text?: string;
  head?: string | boolean;
  title?: string;
  lead?: string;
  kicker?: string;
  sub?: string;
  num?: number | string;
  n?: number | string;
  body?: SlideNode[];
  band?: string | { text: string; sub?: string };
  source?: string;
  bg?: string;
  foot?: boolean;
  items?: unknown[];
  rows?: unknown[];
  x?: number;
  y?: number;
  w?: number | "fit";
  h?: number;
  gap?: number;
  cols?: number | string[];
  widths?: number[];
  arrows?: boolean;
  valign?: "top" | "middle" | "bottom";
  align?: string | string[];
  size?: number | string;
  head_size?: number;
  color?: string;
  fill?: string;
  line?: string;
  dash?: boolean;
  weight?: number;
  bold?: boolean;
  mono?: boolean;
  spacing?: number;
  para_gap?: number;
  pad?: number;
  radius?: number;
  shape?: string;
  corner?: "round" | "square" | "pill";
  icon?: string;
  image?: string;
  name?: string;
  src?: string;
  alt?: string;
  value?: string;
  unit?: string;
  label?: string;
  hot?: number | number[];
  header?: boolean | number;
  first_col?: boolean;
  zebra?: boolean;
  borders?: "rows" | "grid" | "none";
  mono_cols?: number[];
  row_h?: number | number[];
  fills?: [number | "all", number | "all", string][];
  start?: number;
  digits?: number;
  from?: string | [number, number];
  to?: string | [number, number];
  route?: "straight" | "bent";
  label_side?: string;
  offset?: number;
  depth?: number;
};

/** What the app sends: every page ID in order, and the pages that are new or changed (all of them on reset). */
export type SlidesUpdate = { reset: boolean; title: string; theme: string | null; order: string[]; pages: { id: string; body: SlideNode }[] };

/** Where the shown page goes after an update: by its ID, the same index if it was deleted, or the new end when following. */
export function nextIndex(previous: string[], index: number, next: string[], reset: boolean): number {
  if (reset || next.length === 0) return 0;
  const current = previous[index];
  const appended = next.length > previous.length && previous.every((id, position) => next[position] === id);
  if (index === previous.length - 1 && current !== undefined && appended) return next.length - 1;
  const kept = current === undefined ? -1 : next.indexOf(current);
  return kept >= 0 ? kept : Math.min(index, next.length - 1);
}

/** A text run in slides/v1 markup. Nested markup is parsed inside bold, accent, and size runs. */
export type Run = { text?: string; bold?: boolean; accent?: boolean; size?: number; code?: boolean; br?: boolean; href?: string; page?: string; runs?: Run[] };

export function runs(value: string): Run[] {
  const result: Run[] = [];
  const pattern = /\\([\\*`[\]<{}])|\*\*\*(.+?)\*\*\*|\*\*(.+?)\*\*|\{(\d+(?:\.\d+)?):(.+?)\}|`([^`]+)`|\[([^\]]+)\]\(((?:[^()\s]|\([^()\s]*\))+)\)|<br>/g;
  let index = 0;
  for (const match of value.matchAll(pattern)) {
    if (match.index > index) result.push({ text: value.slice(index, match.index) });
    const [whole, escaped, accent, bold, size, sized, code, name, target = ""] = match;
    if (escaped !== undefined) result.push({ text: escaped });
    else if (accent !== undefined) result.push({ bold: true, accent: true, runs: runs(accent) });
    else if (bold !== undefined) result.push({ bold: true, runs: runs(bold) });
    else if (sized !== undefined) result.push({ size: Number(size), runs: runs(sized) });
    else if (code !== undefined) result.push({ text: code, code: true });
    else if (whole === "<br>") result.push({ br: true });
    else if (/^https?:\/\//i.test(target)) result.push({ text: name, href: target });
    else if (/^#page_/.test(target)) result.push({ text: name, page: target.slice(1) });
    else result.push({ text: name });
    index = match.index + whole.length;
  }
  if (index < value.length) result.push({ text: value.slice(index) });
  return result;
}

const px = (inches: number) => `${inches * IN}px`;

function element<K extends keyof HTMLElementTagNameMap>(tag: K, className?: string, style: Partial<CSSStyleDeclaration> = {}): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (className) node.className = className;
  Object.assign(node.style, style);
  return node;
}

function svg<K extends keyof SVGElementTagNameMap>(tag: K, attributes: Record<string, string>): SVGElementTagNameMap[K] {
  const node = document.createElementNS("http://www.w3.org/2000/svg", tag);
  for (const [name, value] of Object.entries(attributes)) node.setAttribute(name, value);
  return node;
}

/** Rendering state of one page: its colors, the text and accent colors on the current ground, and arrows to draw last. */
type Context = { colors: Record<string, string>; ink: string; accent: string; arrows: { node: SlideNode; frame: HTMLElement }[] };

const paint = (context: Context, name: string | undefined, fallback?: string) => (name ? context.colors[name] : undefined) ?? fallback ?? "";

/** The context for content on a fill: white text on dark fills, as desk-tools does. */
function on(context: Context, fill: string | undefined): Context {
  if (!fill) return context;
  const dark = onFill[fill];
  return { ...context, ink: paint(context, dark?.[0] ?? "TEXT"), accent: paint(context, dark?.[1] ?? "RED_TEXT") };
}

function appendRunList(parent: HTMLElement, list: Run[], context: Context): void {
  for (const run of list) {
    if (run.runs) {
      const span = element("span", undefined, {
        fontWeight: run.bold ? "700" : "", color: run.accent ? context.accent : "", fontSize: run.size ? `${run.size}px` : "",
      });
      appendRunList(span, run.runs, context);
      parent.append(span);
    } else if (run.br) {
      parent.append(element("br"));
    } else if (run.href || run.page) {
      const link = element("a");
      link.textContent = run.text ?? "";
      link.href = run.href ?? "#";
      if (run.page) link.dataset.page = run.page;
      parent.append(link);
    } else {
      parent.append(run.text ?? "");
    }
  }
}

/** Paragraphs of a text value; every paragraph starting with "- " makes a bullet list. */
function appendText(parent: HTMLElement, value: string, context: Context, paraGap = 0): void {
  for (const paragraph of paragraphs(value)) {
    if ("bullets" in paragraph) {
      const list = element("ul");
      for (const bullet of paragraph.bullets) {
        const item = element("li", undefined, { marginTop: `${paraGap}px` });
        appendRunList(item, runs(bullet), context);
        list.append(item);
      }
      parent.append(list);
    } else {
      const line = element("p", undefined, { marginTop: parent.childElementCount ? `${paraGap}px` : "" });
      appendRunList(line, runs(paragraph.text), context);
      parent.append(line);
    }
  }
}

/** A box's own size and frame position. Inside a frame the box is placed by x and y. */
function size(node: HTMLElement, spec: SlideNode, inFrame: boolean): void {
  if (typeof spec.w === "number") Object.assign(node.style, { width: px(spec.w), flex: "none" });
  if (spec.w === "fit") Object.assign(node.style, { width: "max-content", flex: "none" });
  if (spec.h !== undefined) node.style.height = px(spec.h);
  if (inFrame) Object.assign(node.style, { position: "absolute", left: px(spec.x ?? 0), top: px(spec.y ?? 0) });
  if (spec.id) node.dataset.id = spec.id;
}

const numSizes: Record<string, [number, number]> = { xsmall: [0.22, 9], small: [0.3, 11], medium: [0.36, 14], large: [0.48, 18] };

function numMark(value: number | string, sizeName: string | undefined, fill: string, shape: string | undefined, digits?: number): HTMLElement {
  const [diameter, font] = numSizes[sizeName ?? "medium"] ?? numSizes.medium!;
  const node = element("span", "num", {
    height: px(diameter), minWidth: px(diameter), fontSize: `${font}px`, background: fill,
    borderRadius: shape === "round_rectangle" ? "6px" : "50%", padding: shape === "round_rectangle" ? "0 6px" : "0",
  });
  node.textContent = typeof value === "number" && digits ? String(value).padStart(digits, "0") : String(value);
  return node;
}

/** A Lucide icon (`lucide:` and other sets' names that Lucide also has), or a small circle when Lucide has no such icon. */
function iconMark(name: string, sizeIn: number, color: string): Element {
  const icons = (globalThis as unknown as { dahliaCanvasIcons?: Record<string, [string, Record<string, string | number>][]> }).dahliaCanvasIcons;
  const data = icons?.[lucideKey(name.replace(/^[a-z-]+:/, ""))];
  const node = svg("svg", { viewBox: "0 0 24 24", width: String(sizeIn * IN), height: String(sizeIn * IN), class: "icon", style: `color:${color}` });
  if (!data) {
    node.append(svg("circle", { cx: "12", cy: "12", r: "8" }));
    return node;
  }
  for (const [tag, attributes] of data) {
    node.append(svg(tag as keyof SVGElementTagNameMap, Object.fromEntries(Object.entries(attributes).map(([key, value]) => [key, String(value)]))));
  }
  return node;
}

/** Images from files Dahlia keeps; URLs and desk-tools assets are not loaded and show as an outlined placeholder. */
function imageNode(src: string, alt: string | undefined, context: Context, sizeIn?: number): HTMLElement {
  if (/^file_/.test(src)) {
    const image = element("img", "image");
    image.src = `dahlia-slides://file/${src}`;
    image.alt = alt ?? "";
    if (sizeIn) Object.assign(image.style, { width: px(sizeIn), height: px(sizeIn) });
    return image;
  }
  const placeholder = element("div", "placeholder", { borderColor: paint(context, "RULE"), color: paint(context, "SUB") });
  if (sizeIn) Object.assign(placeholder.style, { width: px(sizeIn), height: px(sizeIn), minHeight: "0", flex: "none" });
  placeholder.textContent = alt ?? "";
  return placeholder;
}

/** A card's or list item's mark: a number, an icon, or an image. */
function mark(spec: { num?: number | string; icon?: string; image?: string }, context: Context, list?: SlideNode): HTMLElement | Element | undefined {
  const sizeName = typeof list?.size === "string" ? list.size : "medium";
  const diameter = numSizes[sizeName]?.[0] ?? 0.36;
  if (spec.num !== undefined) return numMark(spec.num, sizeName, paint(context, list?.fill ?? "RED"), list?.shape, list?.digits);
  if (spec.icon) return iconMark(spec.icon, diameter, paint(context, list?.color, context.ink));
  if (spec.image) return imageNode(spec.image, undefined, context, diameter);
  return undefined;
}

function textNode(spec: SlideNode, context: Context, inFrame: boolean, label = false): HTMLElement {
  const fill = spec.fill ?? (label ? "PANEL" : undefined);
  const inner = on(context, fill);
  const fontSize = typeof spec.size === "number" ? spec.size : 11;
  const node = element("div", label ? "text label" : "text", {
    fontSize: `${fontSize}px`, color: paint(context, spec.color, label && !onFill[fill ?? ""] ? paint(context, "HEAD") : inner.ink),
    fontWeight: spec.bold ?? label ? "700" : "", textAlign: (spec.align as string | undefined) ?? (label ? "center" : ""),
    lineHeight: spec.spacing ? `${spec.spacing / 100}` : "", fontFamily: spec.mono ? "ui-monospace, Menlo, monospace" : "",
  });
  if (fill || spec.line) {
    Object.assign(node.style, {
      background: fill ? paint(context, fill) : "", padding: `${spec.pad !== undefined ? spec.pad * IN : fontSize}px`,
      borderRadius: spec.shape === "ellipse" ? "50%" : spec.shape === "rectangle" ? "0" : px(spec.radius ?? (fill ? RADIUS : 0)),
      border: spec.line ? `${spec.weight ?? 0.75}px ${spec.dash ? "dashed" : "solid"} ${paint(context, spec.line)}` : "",
    });
  }
  if (label) Object.assign(node.style, { minHeight: px(0.4), paddingTop: "0", paddingBottom: "0" });
  const valign = spec.valign ?? (label ? "middle" : undefined);
  if (valign) node.classList.add(`valign-${valign}`);
  appendText(node, spec.text ?? "", inner, spec.para_gap);
  size(node, spec, inFrame);
  return node;
}

function cardNode(spec: SlideNode, context: Context, inFrame: boolean): HTMLElement {
  const fill = spec.fill ?? "CARD";
  const inner = on(context, fill);
  const line = spec.line ?? (fill === "CARD" ? "RULE" : undefined);
  const bodySize = typeof spec.size === "number" ? spec.size : 11;
  const node = element("div", "card", {
    background: paint(context, fill), border: line ? `0.75px solid ${paint(context, line)}` : "",
    borderRadius: spec.corner === "pill" ? "999px" : spec.corner === "square" ? "0" : px(RADIUS), fontSize: `${bodySize}px`, color: inner.ink,
  });
  const marked = mark({ num: spec.num, icon: spec.icon, image: spec.image }, inner, { type: "list", fill: "RED", shape: spec.shape });
  const body = element("div", "card-body");
  if (typeof spec.head === "string") {
    const head = element("div", "card-head", { fontSize: `${spec.head_size ?? bodySize}px`, color: onFill[fill] ? inner.ink : paint(context, "HEAD") });
    appendRunList(head, runs(spec.head), inner);
    body.append(head);
  }
  if (spec.text) appendText(body, spec.text, inner);
  for (const item of spec.items ?? []) {
    const [head, text] = item as [string, string];
    const pair = element("div", "card-item");
    const strong = element("div", "card-head");
    appendRunList(strong, runs(head), inner);
    pair.append(strong);
    appendText(pair, text, inner);
    body.append(pair);
  }
  if (marked) {
    node.classList.add("marked");
    node.append(marked);
  }
  node.append(body);
  if (spec.align === "center") node.classList.add("align-center");
  if (spec.valign) node.classList.add(`valign-${spec.valign}`);
  size(node, spec, inFrame);
  return node;
}

function listNode(spec: SlideNode, context: Context, inFrame: boolean): HTMLElement {
  const node = element("ol", "list", { gap: px(spec.gap ?? 0.16) });
  for (const [index, raw] of (spec.items ?? []).entries()) {
    const item: Exclude<Item, string> = typeof raw === "string" ? { text: raw } : raw as Exclude<Item, string>;
    const own = item.num !== undefined || item.icon || item.image;
    const sign = own ? item : spec.icon ? { icon: spec.icon } : { num: (spec.start ?? 1) + index };
    const row = element("li");
    const signNode = mark(sign, context, spec);
    if (signNode) row.append(signNode);
    const body = element("div", "list-body");
    if (item.head) {
      const head = element("div", "card-head");
      appendRunList(head, runs(item.head), context);
      body.append(head);
    }
    if (item.text) {
      const text = element("div", undefined, { color: item.head ? paint(context, "SUB") : "" });
      appendRunList(text, runs(item.text), context);
      body.append(text);
    }
    row.append(body);
    node.append(row);
  }
  size(node, spec, inFrame);
  return node;
}

function statNode(spec: SlideNode, context: Context, inFrame: boolean): HTMLElement {
  const inner = on(context, spec.fill);
  const valueSize = typeof spec.size === "number" ? spec.size : 32;
  const node = element("div", "stat", {
    background: spec.fill ? paint(context, spec.fill) : "", border: spec.line ? `0.75px solid ${paint(context, spec.line)}` : "",
    textAlign: (spec.align as string | undefined) ?? "", color: inner.ink,
  });
  const value = element("div", "stat-value", { fontSize: `${valueSize}px`, color: paint(context, spec.color, spec.fill === "NAVY" ? paint(context, "RED_ON_NAVY") : paint(context, "RED_TEXT")) });
  value.textContent = spec.value ?? "";
  if (spec.unit) value.append(Object.assign(element("span", undefined, { fontSize: `${valueSize / 2}px` }), { textContent: spec.unit }));
  node.append(value);
  if (spec.label) node.append(Object.assign(element("div", "stat-label"), { textContent: spec.label }));
  if (spec.sub) node.append(Object.assign(element("div", undefined, { color: paint(context, "SUB") }), { textContent: spec.sub }));
  size(node, spec, inFrame);
  return node;
}

function codeNode(spec: SlideNode, context: Context, inFrame: boolean): HTMLElement {
  const node = element("div", "code", { background: paint(context, "NAVY"), fontSize: `${typeof spec.size === "number" ? spec.size : 11}px` });
  if (spec.title) {
    const bar = element("div", "titlebar", { background: paint(context, "PANEL"), color: paint(context, "HEAD") });
    bar.append(element("i"), element("i"), element("i"), Object.assign(element("span"), { textContent: spec.title }));
    node.append(bar);
  }
  const hot = new Set(Array.isArray(spec.hot) ? spec.hot : spec.hot !== undefined ? [spec.hot] : []);
  const pre = element("pre", undefined, { color: spec.title ? paint(context, "SUB_ON_NAVY") : paint(context, "WHITE") });
  (spec.text ?? "").split("\n").forEach((text, index) => {
    const command = Boolean(spec.title) && text.startsWith("$ ");
    const line = element("div", undefined, {
      color: hot.has(index + 1) ? paint(context, "RED_ON_NAVY") : command ? paint(context, "WHITE") : "",
      fontWeight: hot.has(index + 1) || command ? "700" : "", marginTop: command && index ? "6px" : "",
    });
    line.textContent = text || " ";
    pre.append(line);
  });
  node.append(pre);
  size(node, spec, inFrame);
  return node;
}

function tableNode(spec: SlideNode, context: Context, inFrame: boolean): HTMLElement {
  const rows = (spec.rows ?? []) as Cell[][];
  const header = spec.header === undefined ? 1 : Number(spec.header);
  const columns = tableColumns(rows);
  const count = Math.max(0, ...columns.map((row, r) => row.reduce((end, column, index) => {
    const cell = rows[r]![index]!;
    return Math.max(end, column + (typeof cell === "string" ? 1 : cell.colspan ?? 1));
  }, 0)));
  const table = element("table", `table borders-${spec.borders ?? "rows"}`, { fontSize: `${typeof spec.size === "number" ? spec.size : 11}px` });
  if (spec.widths) {
    const group = element("colgroup");
    const total = spec.widths.reduce((sum, width) => sum + width, 0);
    for (const width of spec.widths) group.append(element("col", undefined, { width: `${(width / total) * 100}%` }));
    table.append(group);
  }
  const aligns = Array.isArray(spec.align) ? spec.align : [];
  const fills = spec.fills ?? [];
  rows.forEach((row, r) => {
    const tr = element("tr", undefined, { height: px(Array.isArray(spec.row_h) ? spec.row_h[r] ?? 0 : spec.row_h ?? 0.36) });
    row.forEach((raw, index) => {
      const cell = typeof raw === "string" ? { text: raw } : raw;
      const column = columns[r]![index]!;
      const head = r < header;
      const first = spec.first_col !== false && column === 0 && !head;
      const fill = cell.fill ?? fills.findLast(([fr, fc]) => (fr === "all" || fr === r + 1) && (fc === "all" || fc === column + 1))?.[2]
        ?? (head ? "NAVY" : spec.zebra && (r - header) % 2 ? "PANEL" : "CARD");
      const inner = on(context, fill);
      const ink = onFill[fill] ? inner.ink : head ? paint(context, "TEXT") : first ? paint(context, "HEAD") : inner.ink;
      const td = element(head ? "th" : "td", undefined, {
        background: paint(context, fill), color: paint(context, cell.color, ink),
        fontWeight: head || first ? "700" : "", textAlign: cell.align ?? aligns[column] ?? "left", verticalAlign: cell.valign ?? spec.valign ?? "middle",
        fontFamily: spec.mono_cols?.includes(column + 1) && !head ? "ui-monospace, Menlo, monospace" : "",
        borderColor: paint(context, "RULE"),
      });
      if (cell.colspan) td.colSpan = cell.colspan;
      if (cell.rowspan) td.rowSpan = cell.rowspan;
      appendText(td, cell.text ?? "", inner);
      tr.append(td);
    });
    table.append(tr);
  });
  table.dataset.columns = String(count);
  const node = element("div", "table-box");
  node.append(table);
  size(node, spec, inFrame);
  return node;
}

/** Gantt and bars reuse the Canvas renderer; their colors come from the theme through the page's CSS variables. */
function chartNode(spec: SlideNode, inFrame: boolean): HTMLElement {
  const node = renderCanvasBlock(spec as unknown as CanvasBlock);
  node.classList.add("chart");
  if (spec.h !== undefined && node.classList.contains("vertical")) {
    node.classList.add("sized-chart");
    const viewport = element("div", "chart-viewport");
    viewport.append(node);
    size(viewport, spec, inFrame);
    return viewport;
  }
  size(node, spec, inFrame);
  return node;
}

/** Fixed labels can exceed an authored height. Fit the entire chart, preserving data and its outer frame. */
function fitCharts(page: HTMLElement): void {
  const sizes = [...page.querySelectorAll<HTMLElement>(".chart-viewport")].map((viewport) => {
    const chart = viewport.firstElementChild as HTMLElement;
    return { chart, height: viewport.getBoundingClientRect().height, needed: chart.scrollHeight };
  });
  for (const { chart, height, needed } of sizes) {
    if (needed <= height) continue;
    const scale = height / needed;
    Object.assign(chart.style, { height: `${needed}px`, width: `${100 / scale}%`, transform: `scale(${scale})` });
  }
}

function frameNode(spec: SlideNode, context: Context, inFrame: boolean): HTMLElement {
  const node = element("div", "frame", { height: px(spec.h ?? 1) });
  for (const item of (spec.items ?? []) as SlideNode[]) appendComponent(node, item, context, true);
  size(node, spec, inFrame);
  return node;
}

function boxNode(spec: SlideNode, context: Context, inFrame: boolean): HTMLElement {
  const node = element("div", "box", {
    background: spec.fill ? paint(context, spec.fill) : "",
    border: spec.line || !spec.fill ? `${spec.weight ?? 0.75}px ${spec.dash ? "dashed" : "solid"} ${paint(context, spec.line ?? "RULE")}` : "",
    borderRadius: spec.shape === "ellipse" ? "50%" : spec.shape === "rectangle" ? "0" : px(spec.radius ?? RADIUS),
  });
  size(node, spec, inFrame);
  return node;
}

/** row, stack, and grid lay their items out with CSS; row arrows are drawn in the gaps between items. */
function containerNode(spec: SlideNode, context: Context, inFrame: boolean): HTMLElement {
  const items = (spec.items ?? []) as SlideNode[];
  const kind = spec.type ?? "stack";
  const node = element("div", kind, { gap: px(spec.gap ?? (kind === "stack" ? 0.24 : 0.3)) });
  if (kind === "grid") node.style.gridTemplateColumns = `repeat(${typeof spec.cols === "number" ? spec.cols : 2}, minmax(0, 1fr))`;
  items.forEach((item, index) => {
    if (kind === "row" && spec.arrows && index > 0) {
      const joint = element("div", "joint", { width: px(0.44), color: paint(context, "SUB") });
      joint.append(svgArrow());
      node.append(joint);
    }
    const child = appendComponent(node, item, context, false);
    if (!child) return;
    if (kind === "row") {
      const ratio = spec.widths?.[index];
      if (ratio !== undefined) child.style.flex = `${ratio} 1 0`;
      else if (item.type === "num" || item.type === "icon" || typeof item.w === "number" || item.w === "fit") child.style.flex = "none";
    }
  });
  if (kind === "row" && spec.arrows) node.style.gap = px(0.08);
  if (spec.valign === "middle") node.classList.add("middle");
  size(node, spec, inFrame);
  return node;
}

function svgArrow(): SVGSVGElement {
  const node = svg("svg", { viewBox: "0 0 32 10", width: "100%", height: "10" });
  node.append(svg("line", { x1: "0", y1: "5", x2: "26", y2: "5", stroke: "currentColor", "stroke-width": "1.25" }));
  node.append(svg("polygon", { points: "32,5 25,1.5 25,8.5", fill: "currentColor" }));
  return node;
}

function appendComponent(parent: HTMLElement, spec: SlideNode, context: Context, inFrame: boolean): HTMLElement | undefined {
  if (spec.type === "arrow") {
    context.arrows.push({ node: spec, frame: parent });
    return undefined;
  }
  const node = render(spec, context, inFrame);
  parent.append(node);
  return node;
}

function render(spec: SlideNode, context: Context, inFrame: boolean): HTMLElement {
  switch (spec.type) {
    case "text": return textNode(spec, context, inFrame);
    case "label": return textNode(spec, context, inFrame, true);
    case "card": return cardNode(spec, context, inFrame);
    case "list": return listNode(spec, context, inFrame);
    case "stat": return statNode(spec, context, inFrame);
    case "code": return codeNode(spec, context, inFrame);
    case "table": return tableNode(spec, context, inFrame);
    case "gantt":
    case "bars": return chartNode(spec, inFrame);
    case "frame": return frameNode(spec, context, inFrame);
    case "box": return boxNode(spec, context, inFrame);
    case "row":
    case "stack":
    case "grid": return containerNode(spec, context, inFrame);
    case "image": {
      const node = element("div", "image-box");
      node.append(imageNode(spec.src ?? "", spec.alt, context));
      size(node, spec, inFrame);
      return node;
    }
    case "icon": {
      const node = element("div", "icon-box");
      node.append(iconMark(spec.name ?? "", typeof spec.size === "number" ? spec.size : 0.4, paint(context, spec.color, context.ink)));
      size(node, spec, inFrame);
      return node;
    }
    case "num": {
      const node = element("div", "num-box");
      node.append(numMark(spec.n ?? "", typeof spec.size === "string" ? spec.size : undefined, paint(context, spec.fill ?? "RED"), spec.shape));
      size(node, spec, inFrame);
      return node;
    }
    default: return element("div");
  }
}

function place(page: HTMLElement, node: HTMLElement, left: number, top: number, width?: number): HTMLElement {
  Object.assign(node.style, { position: "absolute", left: px(left), top: px(top), width: width === undefined ? "" : px(width) });
  page.append(node);
  return node;
}

function chromeText(value: string, fontSize: number, color: string, context: Context, bold = false): HTMLElement {
  const node = element("div", "chrome", { fontSize: `${fontSize}px`, color, fontWeight: bold ? "700" : "" });
  appendRunList(node, runs(value), context);
  return node;
}

/** One page, laid out in the page box. Arrows are drawn by `drawArrows` once the page is in the document. */
export function renderPage(page: HTMLElement, body: SlideNode, colors: Record<string, string>, number: number): Context {
  const type = body.type ?? "page";
  const dark = type === "cover" || type === "divider" || (type === "slide" && Boolean(onFill[body.bg ?? ""]));
  const ground = type === "slide" ? body.bg ?? "BG" : dark ? "NAVY" : "BG";
  const context: Context = { colors, ink: colors.TEXT!, accent: colors.RED_TEXT!, arrows: [] };
  const inner = dark ? { ...context, ink: colors.WHITE!, accent: colors.RED_ON_NAVY! } : context;
  page.replaceChildren();
  // Charts drawn by the Canvas renderer take their colors from these variables.
  for (const [name, value] of Object.entries(colors)) page.style.setProperty(`--${name}`, value);
  page.style.background = paint(context, ground);
  page.style.color = inner.ink;
  if (type === "cover") {
    place(page, chromeText(body.kicker ?? "", 11, colors.RED_ON_NAVY!, inner, true), X, 2.3, W);
    const lines = (body.title ?? "").split("\n").length;
    place(page, chromeText((body.title ?? "").replaceAll("\n", "<br>"), 34, colors.WHITE!, inner, true), X, 2.7, W).style.lineHeight = "1.3";
    if (body.sub) place(page, chromeText(body.sub, 13, colors.RED_ON_NAVY!, inner, true), X, 2.7 + 0.62 * lines + 0.23, W);
    return context;
  }
  if (type === "divider") {
    place(page, chromeText(String(body.num ?? ""), 88, colors.DECOR!, inner, true), X, 1.9, W).style.lineHeight = "1";
    place(page, chromeText(body.title ?? "", 30, colors.WHITE!, inner, true), X, 3.45, W);
    if (body.sub) place(page, chromeText(body.sub, 12.5, colors.RED_ON_NAVY!, inner, true), X, 4.2, W);
    return context;
  }
  if (type === "page") {
    if (body.kicker) place(page, chromeText(body.kicker, 11, colors.RED_TEXT!, inner, true), X, Y_KICK, W);
    place(page, chromeText(body.title ?? "", 24, colors.HEAD!, inner, true), X, Y_TITLE, W).style.whiteSpace = "nowrap";
    if (body.lead) place(page, chromeText(body.lead, 12, inner.ink, inner), X, Y_LEAD, W);
  }
  const top = type === "page" && body.lead ? Y_BODY : Y_BODY_NOLEAD;
  let limit = Y_SRC - 0.08;
  if (type === "page" && body.band) {
    const band = typeof body.band === "string" ? { text: body.band } : body.band;
    const node = element("div", "band", { background: colors.NAVY!, color: colors.WHITE!, bottom: px(7.5 - BAND_BOTTOM), left: px(X), width: px(W) });
    const head = element("div", undefined, { fontSize: "13px", fontWeight: "700" });
    appendRunList(head, runs(band.text), { ...inner, ink: colors.WHITE!, accent: colors.RED_ON_NAVY! });
    node.append(head);
    if (band.sub) node.append(Object.assign(element("div", undefined, { fontSize: "11px", color: colors.SUB_ON_NAVY! }), { textContent: band.sub }));
    page.append(node);
    limit = BAND_BOTTOM - 0.86 - 0.2;
  }
  const content = place(page, element("div", "body", { height: px(limit - top) }), X, top, W);
  for (const item of body.body ?? []) appendComponent(content, item, inner, false);
  if (body.source) {
    const text = /^(出典|Sources?)[：:]/.test(body.source) ? body.source : `出典: ${body.source}`;
    place(page, chromeText(text, 11, colors.SUB!, inner), X, Y_SRC, W);
  }
  if (body.foot !== false) {
    const foot = place(page, element("div", "chrome", { fontSize: "9px", color: dark ? colors.SUB_ON_NAVY! : colors.SUB!, textAlign: "right" }), X, Y_FOOT, W);
    foot.textContent = String(number);
  }
  return context;
}

type Box = Rect & { id: string };

function rectOf(node: Element, origin: DOMRect): Rect {
  const rect = node.getBoundingClientRect();
  return { x: rect.left - origin.left, y: rect.top - origin.top, w: rect.width, h: rect.height };
}

const center = (rect: Rect, side: Side): Point => ({
  x: side === "left" ? rect.x : side === "right" ? rect.x + rect.w : rect.x + rect.w / 2,
  y: side === "top" ? rect.y : side === "bottom" ? rect.y + rect.h : rect.y + rect.h / 2,
});

/** A straight arrow between facing sides, at the middle of the overlap; diagonal between side centers when the boxes do not overlap. */
export function straight(from: Rect, to: Rect): [Point, Point] {
  const apartX = from.x + from.w <= to.x || to.x + to.w <= from.x;
  if (apartX) {
    const [a, b] = from.x < to.x ? [from.x + from.w, to.x] : [from.x, to.x + to.w];
    const top = Math.max(from.y, to.y), bottom = Math.min(from.y + from.h, to.y + to.h);
    if (top < bottom) return [{ x: a, y: (top + bottom) / 2 }, { x: b, y: (top + bottom) / 2 }];
    return [{ x: a, y: from.y + from.h / 2 }, { x: b, y: to.y + to.h / 2 }];
  }
  const [a, b] = from.y < to.y ? [from.y + from.h, to.y] : [from.y, to.y + to.h];
  const left = Math.max(from.x, to.x), right = Math.min(from.x + from.w, to.x + to.w);
  if (left < right) return [{ x: (left + right) / 2, y: a }, { x: (left + right) / 2, y: b }];
  return [{ x: from.x + from.w / 2, y: a }, { x: to.x + to.w / 2, y: b }];
}

/** The sides a bent or sided arrow leaves and enters. */
function sides(from: Rect, to: Rect): [Side, Side] {
  const apartX = from.x + from.w <= to.x || to.x + to.w <= from.x;
  if (apartX) return from.x < to.x ? ["right", "left"] : ["left", "right"];
  return from.y < to.y ? ["bottom", "top"] : ["top", "bottom"];
}

/** Draws every frame arrow over the page. Ends name components anywhere on the page, or `[x, y]` in the arrow's frame. */
export function drawArrows(page: HTMLElement, context: Context): void {
  page.querySelector(":scope > svg.arrows")?.remove();
  page.querySelector(":scope > .arrow-labels")?.remove();
  if (context.arrows.length === 0) return;
  const origin = page.getBoundingClientRect();
  const layer = svg("svg", { class: "arrows", width: "960", height: "540" });
  const labels = element("div", "arrow-labels");
  const boxes = new Map<string, Box>();
  for (const node of page.querySelectorAll<HTMLElement>("[data-id]")) boxes.set(node.dataset.id!, { id: node.dataset.id!, ...rectOf(node, origin) });
  for (const { node: arrow, frame } of context.arrows) {
    const frameRect = rectOf(frame, origin);
    const end = (value: string | [number, number] | undefined): { rect?: Rect; point?: Point; side?: Side } => {
      if (Array.isArray(value)) return { point: { x: frameRect.x + value[0] * IN, y: frameRect.y + value[1] * IN } };
      const exact = boxes.get(value ?? "");
      if (exact) return { rect: exact };
      const match = /^(.+)\.(top|right|bottom|left)$/.exec(value ?? "");
      const rect = boxes.get(match?.[1] ?? value ?? "");
      return { rect, side: match?.[2] as Side | undefined };
    };
    const from = end(arrow.from), to = end(arrow.to);
    let points: Point[];
    if (from.point || to.point) {
      const a = from.point ?? (from.rect ? center(from.rect, "right") : undefined), b = to.point ?? (to.rect ? center(to.rect, "left") : undefined);
      if (!a || !b) continue;
      points = [a, b];
    } else if (from.rect && to.rect) {
      if (from.side && to.side) points = route(center(from.rect, from.side), from.side, center(to.rect, to.side), to.side, arrow.depth === undefined ? 0 : arrow.depth * IN - frameMetrics.lead, [from.rect, to.rect]);
      else if (arrow.route === "bent") {
        const [s1, s2] = sides(from.rect, to.rect);
        points = route(center(from.rect, s1), s1, center(to.rect, s2), s2);
      } else {
        points = straight(from.rect, to.rect);
        if (arrow.offset) {
          const shift = arrow.offset * IN, vertical = points[0]!.x === points[1]!.x;
          points = points.map((point) => vertical ? { x: point.x + shift, y: point.y } : { x: point.x, y: point.y + shift });
        }
      }
    } else continue;
    const color = paint(context, arrow.color ?? "SUB");
    layer.append(svg("polyline", {
      points: points.map((point) => `${point.x},${point.y}`).join(" "), fill: "none", stroke: color, "stroke-width": String(arrow.weight ?? 1.25),
      "stroke-linejoin": "round", ...arrow.dash ? { "stroke-dasharray": "5 4" } : {},
    }));
    if (arrow.head !== false) layer.append(svg("polygon", { points: head(points.at(-1)!, points.at(-2)!), fill: color }));
    const [a, b] = longest(points);
    const middle = { x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 };
    if (arrow.num !== undefined) {
      layer.append(svg("circle", { cx: String(middle.x), cy: String(middle.y), r: String(0.11 * IN), fill: color }));
      const text = svg("text", { x: String(middle.x), y: String(middle.y), fill: paint(context, "WHITE"), "font-size": "9", "font-weight": "700", "text-anchor": "middle", "dominant-baseline": "central" });
      text.textContent = String(arrow.num);
      layer.append(text);
    }
    if (arrow.label) {
      const side = arrow.label_side ?? (a.y === b.y ? "top" : "right");
      const label = element("div", "arrow-label", {
        position: "absolute", width: "max-content", color: paint(context, "SUB"), fontSize: "11px", lineHeight: "1.2",
        left: `${middle.x + (side === "left" ? -6 : side === "right" ? 6 : 0)}px`,
        top: `${middle.y + (side === "top" ? -5 : side === "bottom" ? 5 : 0)}px`,
        transform: side === "top" ? "translate(-50%, -100%)" : side === "bottom" ? "translate(-50%, 0)" : side === "left" ? "translate(-100%, -50%)" : "translate(0, -50%)",
      });
      appendRunList(label, runs(arrow.label), context);
      labels.append(label);
    }
  }
  page.append(layer, labels);
}

function longest(points: Point[]): [Point, Point] {
  let best: [Point, Point] = [points[0]!, points[1] ?? points[0]!];
  for (let index = 1; index < points.length; index++) {
    const a = points[index - 1]!, b = points[index]!;
    if (Math.hypot(b.x - a.x, b.y - a.y) > Math.hypot(best[1].x - best[0].x, best[1].y - best[0].y)) best = [a, b];
  }
  return best;
}

function head(tip: Point, from: Point): string {
  const length = Math.hypot(tip.x - from.x, tip.y - from.y) || 1;
  const dx = (tip.x - from.x) / length, dy = (tip.y - from.y) / length;
  const base = { x: tip.x - dx * 8, y: tip.y - dy * 8 };
  return [tip, { x: base.x - dy * 4, y: base.y + dx * 4 }, { x: base.x + dy * 4, y: base.y - dx * 4 }].map((point) => `${point.x},${point.y}`).join(" ");
}

function post(message: { type: "ready" } | { type: "page"; index: number; count: number }): void {
  (window as unknown as { webkit?: { messageHandlers?: { slides?: { postMessage(value: unknown): void } } } })
    .webkit?.messageHandlers?.slides?.postMessage(message);
}

export function install(page: HTMLElement): void {
  let order: string[] = [];
  const bodies = new Map<string, SlideNode>();
  let index = 0;
  let theme: string | null = null;
  let rendered: { id: string | undefined; body: SlideNode | undefined; index: number; theme: string | null } | undefined;
  const show = () => {
    const id = order[index];
    const body = id === undefined ? undefined : bodies.get(id);
    if (!rendered || rendered.id !== id || rendered.body !== body || rendered.index !== index || rendered.theme !== theme) {
      if (!body) {
        page.replaceChildren(Object.assign(element("div", "empty"), { textContent: "ページがありません" }));
        page.style.background = palette(theme).BG!;
      } else {
        const context = renderPage(page, body, palette(theme), index + 1);
        fitCharts(page);
        drawArrows(page, context);
      }
      rendered = { id, body, index, theme };
    }
    post({ type: "page", index, count: order.length });
  };
  const go = (target: number) => {
    if (target < 0 || target >= order.length || target === index) return;
    index = target;
    show();
  };
  (window as unknown as { dahliaSlides: { apply(update: SlidesUpdate): void } }).dahliaSlides = {
    apply(update) {
      if (update.reset) {
        bodies.clear();
        rendered = undefined;
      }
      for (const { id, body } of update.pages) bodies.set(id, body);
      for (const id of [...bodies.keys()]) if (!update.order.includes(id)) bodies.delete(id);
      index = nextIndex(order, index, update.order, update.reset);
      order = update.order;
      theme = update.theme;
      show();
    },
  };
  document.addEventListener("keydown", (event) => {
    if (event.key === "ArrowRight") go(index + 1);
    else if (event.key === "ArrowLeft") go(index - 1);
  });
  document.addEventListener("click", (event) => {
    const link = (event.target as Element | null)?.closest?.("a");
    if (!link || link.getAttribute("href") !== "#") return;
    event.preventDefault();
    const target = link.dataset.page;
    if (target) go(order.indexOf(target));
  });
  post({ type: "ready" });
}

if (typeof document !== "undefined") {
  const page = document.getElementById("page");
  if (page) install(page);
}
