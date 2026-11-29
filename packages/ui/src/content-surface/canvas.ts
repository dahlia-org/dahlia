// Meeting Canvas surface for the macOS app. Swift validates the `canvas/v1` blocks and sends the changed ones;
// this page only renders. Rendering runs in the WebContent process, so a slow layout never stops the app's main thread.
import { reconcile, type RowContainer } from "./transcript";

type Tone = "accent" | "positive" | "caution" | "critical" | "muted";

export type CanvasBlock = {
  id?: string;
  type: "text" | "label" | "card" | "list" | "stat" | "table" | "code" | "row" | "grid" | "html";
  text?: string;
  head?: string;
  value?: string;
  unit?: string;
  label?: string;
  title?: string;
  html?: string;
  tone?: Tone;
  ordered?: boolean;
  header?: boolean;
  cols?: number;
  height?: number;
  rows?: string[][];
  items?: (string | CanvasBlock)[];
};

export type CanvasUpdate = {
  reset?: boolean;
  title: string;
  /** Every top-level block ID in display order. Blocks missing here are removed. */
  order: string[];
  /** Only new or changed top-level blocks. */
  blocks: CanvasBlock[];
  baseSize: number;
  maxWidth: string;
};

/** A run of inline text: plain, bold, or a link. Links are http or https only; anything else stays plain text. */
export type Inline = { text: string; bold?: boolean; href?: string };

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
  const pattern = /\*\*(.+?)\*\*|\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g;
  let index = 0;
  for (const match of value.matchAll(pattern)) {
    if (match.index > index) result.push({ text: value.slice(index, match.index) });
    const [, bold, name = "", href] = match;
    result.push(bold !== undefined ? { text: bold, bold: true } : { text: name, href });
    index = match.index + match[0].length;
  }
  if (index < value.length) result.push({ text: value.slice(index) });
  return result;
}

/** The html block's document. Scripts stay off through the iframe sandbox; this policy also blocks every load. */
export function htmlDocument(html: string): string {
  return '<meta http-equiv="Content-Security-Policy" content="default-src \'none\'; style-src \'unsafe-inline\'; img-src data:">'
    + "<style>:root{color-scheme:light dark;font:-apple-system-body}body{margin:8px}</style>" + html;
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
    } else if (run.bold) {
      const bold = element("strong");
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

function heading(parent: HTMLElement, value: string | undefined): void {
  if (value === undefined) return;
  const head = element("div", "head");
  appendInline(head, value);
  parent.append(head);
}

export function renderBlock(block: CanvasBlock): HTMLElement {
  const node = element("div", `block ${block.type}${block.tone ? ` tone-${block.tone}` : ""}`);
  switch (block.type) {
    case "text":
      appendText(node, block.text ?? "");
      break;
    case "label":
      appendInline(node, block.text ?? "");
      break;
    case "card":
      heading(node, block.head);
      if (block.text !== undefined) appendText(node, block.text);
      break;
    case "list": {
      heading(node, block.head);
      const list = element(block.ordered ? "ol" : "ul");
      for (const item of block.items ?? []) {
        if (typeof item !== "string") continue;
        const entry = element("li");
        appendInline(entry, item);
        list.append(entry);
      }
      node.append(list);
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
      break;
    }
    case "table": {
      const table = element("table");
      (block.rows ?? []).forEach((row, index) => {
        const line = element("tr");
        for (const cell of row) {
          const entry = element(index === 0 && block.header !== false ? "th" : "td");
          appendInline(entry, cell);
          line.append(entry);
        }
        table.append(line);
      });
      node.append(table);
      break;
    }
    case "code": {
      heading(node, block.title);
      const code = element("pre");
      code.textContent = block.text ?? "";
      node.append(code);
      break;
    }
    case "row":
    case "grid":
      if (block.type === "grid") node.style.setProperty("--cols", String(block.cols ?? 2));
      for (const item of block.items ?? []) if (typeof item === "object") node.append(renderBlock(item));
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
      document.documentElement.style.setProperty("--base", `${update.baseSize}px`);
      document.documentElement.style.setProperty("--max-width", update.maxWidth);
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
    },
  };
  post({ type: "ready" });
}

if (typeof document !== "undefined") {
  const root = document.getElementById("blocks");
  const title = document.getElementById("title");
  if (root && title) install(root, title);
}
