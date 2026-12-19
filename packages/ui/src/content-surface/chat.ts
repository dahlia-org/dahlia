// Chat conversation surface for the macOS app. Swift builds the rows (with their text already localized) and sends
// only the rows that changed; this page renders them. Layout runs in the WebContent process, so a long or fast reply
// never stops the app's main thread. Open and closed disclosures are page state: a reload starts them closed again.
import { Brain, Calendar, Check, ChevronDown, ChevronRight, ChevronUp, Copy, Eraser, FileText, Info, LayoutGrid, Shrink,
  Square, TriangleAlert, Wrench, type IconNode } from "lucide";
import { markdownBlocks } from "./chat-markdown";
import { reconcile, type RowContainer } from "./transcript";

type Avatar = { url: string; color: string };
type Tool = { title: string; failed?: string; input?: string; output?: string };
type Section = { label?: string; code?: string; detail?: string };
export type Approval = {
  id: string;
  title: string;
  reason?: string;
  sections: Section[];
  note?: string;
  enabled: boolean;
  deny: string;
  actions: { label: string; help?: string; primary: boolean }[];
};
export type Thread = {
  id: string;
  title: string;
  detail: string;
  status: "active" | "waiting" | "done" | "failed" | "interrupted" | "none";
  statusLabel: string;
  /** Shown at the trailing edge; while `startedAt` is set it is replaced by the time since then. */
  trailing: string;
  startedAt?: number;
  stoppable: boolean;
  approvals: Approval[];
};

export type ChatRow =
  | { kind: "divider"; id: string; title: string; icon: "meeting" | "project" | "fresh" | "compaction"; meetingID?: string; busy?: boolean }
  | { kind: "user"; id: string; text: string; steer?: string; images: string[]; references: { id: string; name: string }[]; time?: string; copy?: string }
  | { kind: "assistant"; id: string; markdown: string; reasoning?: string; reasoningTitle: string; tools: Tool[]; toolsTitle?: string; time?: string; copy?: string }
  | { kind: "notice"; id: string; text: string; level: "info" | "warning" | "error" }
  | { kind: "thinking"; id: string; text: string }
  | { kind: "work"; id: string; title: string; avatar?: Avatar; steps: ChatRow[] }
  | { kind: "running"; id: string; title: string; startedAt?: number; avatar?: Avatar }
  | { kind: "threads"; id: string; header?: { title: string; detail?: string }; threads: Thread[]; notification: boolean; error?: string };

export type ChatStrings = { copy: string; copied: string; stop: string; expand: string; collapse: string; workingFor: string;
  attachedImage: string; imageUnavailable: string };

export type ChatUpdate = {
  seq: number;
  reset?: boolean;
  scrollToTop?: boolean;
  linkBaseURL?: string;
  /** Every row ID in display order. Rows missing here are removed. */
  order: string[];
  /** Only new or changed rows. */
  rows: ChatRow[];
  baseSize: number;
  maxWidth: string;
  locale: string;
  language: string;
  strings: ChatStrings;
};

type Rect = { x: number; y: number; width: number; height: number };
type Message =
  | { type: "ready" }
  | { type: "presented"; seq: number }
  | { type: "copy"; text: string }
  | { type: "openThread"; id: string }
  | { type: "stopThread"; id: string }
  | { type: "decide"; thread: string; request: string; action: number }
  | { type: "showMeeting"; id: string; rect: Rect }
  | { type: "showReference"; id: string; rect: Rect };

const icons: Record<string, IconNode> = {
  brain: Brain, calendar: Calendar, check: Check, down: ChevronDown, right: ChevronRight, up: ChevronUp, copy: Copy,
  fresh: Eraser, meeting: FileText, info: Info, project: LayoutGrid, compaction: Shrink, stop: Square,
  warning: TriangleAlert, error: TriangleAlert, tool: Wrench,
};

/** One line of a long thought, for a collapsed reasoning row. */
export function reasoningPreview(text: string): string {
  return text.slice(0, 400).split(/\r?\n/).filter((line) => line.length > 0).join(" ");
}

/** Elapsed time as hours, minutes and seconds, two units at most, in the app's locale. */
export function formatElapsed(milliseconds: number, locale: string): string {
  const total = Math.max(0, Math.round(milliseconds / 1000));
  const parts = { hours: Math.floor(total / 3600), minutes: Math.floor(total / 60) % 60, seconds: total % 60 };
  const units = (["hours", "minutes", "seconds"] as const).filter((unit) => parts[unit] > 0);
  const shown = (units.length === 0 ? ["seconds" as const] : units.slice(0, 2));
  const duration = Object.fromEntries(shown.map((unit) => [unit, parts[unit]]));
  const DurationFormat = (Intl as unknown as { DurationFormat?: new (locale: string, options: object) => { format(value: object): string } })
    .DurationFormat;
  return DurationFormat ? new DurationFormat(locale, { style: "narrow", secondsDisplay: total === 0 ? "always" : "auto" }).format(duration) : shown.map((unit) => `${parts[unit]}${unit[0]}`).join(" ");
}

/**
 * Updates `container` so its children show `blocks`, replacing only the blocks whose HTML changed. Text selection and
 * layout of the unchanged blocks survive while a reply streams in.
 */
export function applyBlocks(container: { children: ArrayLike<{ innerHTML: string }>; append(html: string): void; truncate(count: number): void },
  previous: string[], blocks: string[]): void {
  for (const [index, html] of blocks.entries()) {
    if (index >= container.children.length) container.append(html);
    else if (previous[index] !== html) container.children[index]!.innerHTML = html;
  }
  if (container.children.length > blocks.length) container.truncate(blocks.length);
}

function post(message: Message): void {
  (window as unknown as { webkit?: { messageHandlers?: { chat?: { postMessage(value: Message): void } } } })
    .webkit?.messageHandlers?.chat?.postMessage(message);
}

function svg(name: string): SVGSVGElement {
  const namespace = "http://www.w3.org/2000/svg";
  const node = document.createElementNS(namespace, "svg");
  for (const [key, value] of Object.entries({ viewBox: "0 0 24 24", fill: "none", stroke: "currentColor", "stroke-width": "2",
    "stroke-linecap": "round", "stroke-linejoin": "round", "aria-hidden": "true", class: "icon" })) node.setAttribute(key, value);
  for (const [tag, attributes] of icons[name] ?? []) {
    const child = document.createElementNS(namespace, tag);
    for (const [key, value] of Object.entries(attributes)) if (value !== undefined) child.setAttribute(key, String(value));
    node.append(child);
  }
  return node;
}

function element<K extends keyof HTMLElementTagNameMap>(tag: K, className?: string, text?: string): HTMLElementTagNameMap[K] {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text !== undefined) node.textContent = text;
  return node;
}

function rectOf(node: Element): Rect {
  const bounds = node.getBoundingClientRect();
  return { x: bounds.x, y: bounds.y, width: bounds.width, height: bounds.height };
}

export function install(root: HTMLElement): void {
  const nodes = new Map<string, HTMLElement>();
  const rows = new Map<string, ChatRow>();
  /** Disclosures the user flipped from their default. */
  const flipped = new Set<string>();
  const renderedBlocks = new WeakMap<HTMLElement, string[]>();
  const scroller = document.scrollingElement ?? document.documentElement;
  const container: RowContainer<HTMLElement> = {
    get firstChild() { return root.firstElementChild as HTMLElement | null; },
    nextSibling: (node) => node.nextElementSibling as HTMLElement | null,
    insertBefore: (node, before) => { root.insertBefore(node, before); },
    remove: (node) => { node.remove(); },
  };
  let strings: ChatStrings = { copy: "Copy", copied: "Copied", stop: "Stop", expand: "Expand", collapse: "Collapse", workingFor: "%@",
    attachedImage: "Attached image", imageUnavailable: "Image unavailable" };
  let locale = "en";
  let linkBaseURL: string | undefined;
  let following = true;

  const isOpen = (key: string, byDefault = false) => byDefault !== flipped.has(key);
  const atBottom = () => scroller.scrollHeight - scroller.scrollTop - scroller.clientHeight < 24;
  const scrollToBottom = () => { scroller.scrollTop = scroller.scrollHeight; };

  /** A button that opens and closes `key`, labeled by `content`, with a chevron. */
  const disclosure = (key: string, content: Node[], open: boolean, className = "step") => {
    const button = element("button", `disclosure ${className}`);
    button.type = "button";
    button.dataset.toggle = key;
    button.setAttribute("aria-expanded", String(open));
    button.append(...content, svg(open ? "down" : "right"));
    return button;
  };

  const markdownBody = (target: HTMLElement, markdown: string) => {
    const blocks = markdownBlocks(markdown, linkBaseURL);
    applyBlocks({
      children: target.children,
      append: (html) => {
        const block = element("div", "md-block");
        block.innerHTML = html;
        target.append(block);
      },
      truncate: (count) => { while (target.children.length > count) target.lastElementChild!.remove(); },
    }, renderedBlocks.get(target) ?? [], blocks);
    renderedBlocks.set(target, blocks);
    for (const button of target.querySelectorAll<HTMLElement>("[data-icon]")) {
      if (!button.firstChild) {
        button.append(svg(button.dataset.icon!));
        button.setAttribute("aria-label", strings.copy);
      }
    }
  };

  const footer = (row: { id: string; time?: string; copy?: string }, trailing: boolean) => {
    const bar = element("div", trailing ? "footer trailing" : "footer");
    if (row.time && trailing) bar.append(element("span", "time", row.time));
    if (row.copy) {
      const copy = element("button", "icon-button");
      copy.type = "button";
      copy.dataset.action = "copy";
      copy.dataset.id = row.id;
      copy.setAttribute("aria-label", strings.copy);
      copy.append(svg("copy"));
      bar.append(copy);
    }
    if (row.time && !trailing) bar.append(element("span", "time", row.time));
    return bar;
  };

  const avatar = (value?: Avatar) => {
    if (!value) return [];
    const tile = element("span", "avatar");
    tile.style.background = value.color;
    const image = element("img");
    image.src = value.url;
    image.alt = "";
    tile.append(image);
    return [tile];
  };

  const tools = (key: string, list: Tool[], title?: string) => {
    const box = element("div", "tools");
    const toolRow = (tool: Tool, toolKey: string) => {
      const label: Node[] = [svg("tool"), element("span", "label", tool.title)];
      if (tool.failed) {
        const warning = svg("warning");
        warning.classList.add("failed");
        warning.removeAttribute("aria-hidden");
        warning.setAttribute("role", "img");
        warning.setAttribute("aria-label", tool.failed);
        label.push(warning);
      }
      if (tool.input === undefined && tool.output === undefined) {
        const line = element("div", "step");
        line.append(...label);
        return [line];
      }
      const open = isOpen(toolKey);
      const parts: Node[] = [disclosure(toolKey, label, open)];
      if (open) {
        const payload = element("div", "payload");
        if (tool.input !== undefined) payload.append(element("pre", "input", tool.input));
        if (tool.output !== undefined) payload.append(element("pre", "output", tool.output));
        parts.push(payload);
      }
      return parts;
    };
    if (list.length === 1) {
      box.append(...toolRow(list[0]!, `${key}:0`));
      return box;
    }
    const open = isOpen(key);
    box.append(disclosure(key, [svg("tool"), element("span", "label", title ?? "")], open));
    if (open) {
      const inner = element("div", "nested");
      for (const [index, tool] of list.entries()) inner.append(...toolRow(tool, `${key}:${index}`));
      box.append(inner);
    }
    return box;
  };

  const renderAssistant = (target: HTMLElement, row: Extract<ChatRow, { kind: "assistant" }>, showsFooter: boolean,
    previous?: Extract<ChatRow, { kind: "assistant" }>) => {
    // Kept elements, so the reply's unchanged blocks are not laid out again on every streamed chunk.
    let reasoning = target.querySelector<HTMLElement>(":scope > .reasoning");
    let body = target.querySelector<HTMLElement>(":scope > .markdown");
    if (!body) {
      reasoning = element("div", "reasoning");
      body = element("div", "markdown");
      target.replaceChildren(reasoning, body);
    }
    if (!previous || previous.reasoning !== row.reasoning || previous.reasoningTitle !== row.reasoningTitle) {
      reasoning!.replaceChildren();
      if (row.reasoning) {
        const key = `r:${row.id}`;
        const open = isOpen(key);
        reasoning!.append(disclosure(key, [svg("brain"), element("span", "label", open ? row.reasoningTitle : reasoningPreview(row.reasoning))], open));
        if (open) {
          const text = element("div", "markdown nested");
          markdownBody(text, row.reasoning);
          reasoning!.append(text);
        }
      }
    }
    markdownBody(body, row.markdown);
    target.querySelector(":scope > .footer")?.remove();
    const sameTools = previous && previous.toolsTitle === row.toolsTitle && previous.tools.length === row.tools.length
      && previous.tools.every((tool, index) => {
        const current = row.tools[index]!;
        return tool.title === current.title && tool.failed === current.failed && tool.input === current.input && tool.output === current.output;
      });
    if (!sameTools) {
      target.querySelector(":scope > .tools")?.remove();
      if (row.tools.length > 0) target.append(tools(`t:${row.id}`, row.tools, row.toolsTitle));
    }
    if (showsFooter && (row.copy || row.time)) target.append(footer(row, false));
  };

  const renderUser = (target: HTMLElement, row: Extract<ChatRow, { kind: "user" }>, showsFooter: boolean) => {
    const bubble = element("div", "bubble");
    if (row.images.length > 0) {
      const images = element("div", "images");
      for (const url of row.images) {
        const image = element("img");
        image.alt = strings.attachedImage;
        image.onerror = () => { image.alt = strings.imageUnavailable; };
        image.src = url;
        images.append(image);
      }
      bubble.append(images);
    }
    if (row.references.length > 0) {
      const references = element("div", "references");
      for (const reference of row.references) {
        const badge = element("button", "reference");
        badge.type = "button";
        badge.dataset.action = "reference";
        badge.dataset.id = reference.id;
        badge.append(svg("calendar"), element("span", undefined, reference.name));
        references.append(badge);
      }
      bubble.append(references);
    }
    if (row.text) bubble.append(element("p", "text", row.text));
    const parts: Node[] = [];
    if (row.steer) parts.push(element("div", "steer", row.steer));
    parts.push(bubble);
    if (showsFooter) parts.push(footer(row, true));
    target.replaceChildren(...parts);
  };

  const approvalCard = (thread: string, approval: Approval) => {
    const card = element("div", "approval");
    card.append(element("div", "approval-title", approval.title));
    const details = element("div", "approval-details");
    if (approval.reason) details.append(element("p", undefined, approval.reason));
    for (const section of approval.sections) {
      const region = element("div", "approval-section");
      if (section.label) region.append(element("div", "approval-label", section.label));
      if (section.code !== undefined) region.append(element("pre", undefined, section.code));
      if (section.detail) region.append(element("div", "approval-detail", section.detail));
      details.append(region);
    }
    if (approval.note) details.append(element("p", "approval-note", approval.note));
    card.append(details);
    const actions = element("div", "approval-actions");
    const button = (label: string, index: number, primary: boolean) => {
      const node = element("button", primary ? "pill primary" : "pill", label);
      node.type = "button";
      node.disabled = !approval.enabled;
      Object.assign(node.dataset, { action: "decide", thread, request: approval.id, index: String(index) });
      return node;
    };
    const approvals = element("div", "approval-allow");
    approvals.append(...approval.actions.map((action, index) => button(action.label, index, action.primary)));
    actions.append(button(approval.deny, -1, false), approvals);
    card.append(actions);
    // What a broader approval covers, such as the commands "allow similar" lets run, stays readable before deciding.
    for (const action of approval.actions) if (action.help) card.append(element("p", "approval-note", action.help));
    return card;
  };

  const elapsedText = (startedAt: number, template?: string) => {
    const text = formatElapsed(Date.now() - startedAt, locale);
    return template ? template.replace("%@", text) : text;
  };

  const threadRow = (thread: Thread, notification: boolean) => {
    const line = element("div", "thread");
    const open = element("button", "thread-open");
    open.type = "button";
    Object.assign(open.dataset, { action: "open-thread", id: thread.id });
    const icon = element("span", `thread-status ${thread.status}`);
    icon.setAttribute("role", "img");
    icon.setAttribute("aria-label", thread.statusLabel);
    const text = element("span", "thread-text");
    text.append(element("span", "thread-title", thread.title), element("span", "thread-detail", thread.detail || " "));
    const trailing = element("span", "thread-trailing", thread.startedAt === undefined ? thread.trailing : elapsedText(thread.startedAt));
    if (thread.startedAt !== undefined) trailing.dataset.started = String(thread.startedAt);
    open.append(icon, text, trailing, svg("right"));
    line.append(open);
    if (!notification && thread.stoppable) {
      const stop = element("button", "icon-button");
      stop.type = "button";
      Object.assign(stop.dataset, { action: "stop-thread", id: thread.id });
      stop.setAttribute("aria-label", strings.stop);
      stop.append(svg("stop"));
      line.append(stop);
    }
    const parts: Node[] = [line];
    for (const approval of thread.approvals) parts.push(approvalCard(thread.id, approval));
    return parts;
  };

  const runHeader = (title: string, value?: Avatar, startedAt?: number, toggle?: { key: string; open: boolean }) => {
    const label = element("span", "run-title", startedAt === undefined ? title : elapsedText(startedAt, strings.workingFor));
    if (startedAt !== undefined) Object.assign(label.dataset, { started: String(startedAt), template: strings.workingFor });
    const content: Node[] = [...avatar(value), label];
    const header = toggle ? disclosure(toggle.key, content, toggle.open, "run") : element("div", "run");
    if (!toggle) header.append(...content);
    return header;
  };

  const render = (target: HTMLElement, row: ChatRow, showsFooter = true, previous?: ChatRow) => {
    target.className = `row ${row.kind}`;
    target.dataset.rowId = row.id;
    switch (row.kind) {
      case "assistant":
        renderAssistant(target, row, showsFooter, previous?.kind === "assistant" ? previous : undefined);
        return;
      case "user":
        renderUser(target, row, showsFooter);
        return;
      case "divider": {
        const label = row.meetingID ? element("button", "divider-label") : element("span", "divider-label");
        if (label instanceof HTMLButtonElement) {
          label.type = "button";
          Object.assign(label.dataset, { action: "meeting", id: row.meetingID });
        }
        label.append(svg(row.icon), element("span", undefined, row.title));
        if (row.busy) label.append(element("span", "spinner"));
        target.replaceChildren(element("span", "rule"), label, element("span", "rule"));
        return;
      }
      case "notice": {
        const key = `n:${row.id}`;
        const open = isOpen(key);
        const parts: Node[] = [disclosure(key, [svg(row.level), element("span", "label", row.text.replaceAll("\n", " "))], open, `notice-toggle ${row.level}`)];
        if (open) parts.push(element("pre", "notice-detail", row.text));
        target.replaceChildren(...parts);
        return;
      }
      case "thinking": {
        const dots = element("span", "dots");
        dots.append(element("span"), element("span"), element("span"));
        target.replaceChildren(element("span", undefined, row.text), dots);
        target.setAttribute("aria-label", row.text);
        return;
      }
      case "running":
        target.replaceChildren(runHeader(row.title, row.avatar, row.startedAt), element("hr"));
        return;
      case "work": {
        const key = `w:${row.id}`;
        const open = row.steps.length > 0 && isOpen(key);
        const parts: Node[] = [row.steps.length > 0 ? runHeader(row.title, row.avatar, undefined, { key, open }) : runHeader(row.title, row.avatar), element("hr")];
        if (open) {
          for (const step of row.steps) {
            const child = element("div");
            render(child, step, false);
            parts.push(child);
          }
        }
        target.replaceChildren(...parts);
        return;
      }
      case "threads": {
        const key = `h:${row.id}`;
        const open = !row.header || isOpen(key, true);
        const parts: Node[] = [];
        if (row.header) {
          const text = element("span", "thread-text");
          text.append(element("span", "thread-title", row.header.title));
          if (row.header.detail) text.append(element("span", "thread-detail", row.header.detail));
          const header = element("button", "threads-header");
          header.type = "button";
          header.dataset.toggle = key;
          header.setAttribute("aria-expanded", String(open));
          header.append(text, svg(open ? "up" : "down"));
          parts.push(header);
        }
        if (open) {
          const list = element("div", row.notification ? "thread-list notification" : "thread-list");
          for (const thread of row.threads) list.append(...threadRow(thread, row.notification));
          if (row.error) list.append(element("p", "error", row.error));
          parts.push(list);
        }
        target.replaceChildren(...parts);
        return;
      }
    }
  };

  const rerender = (id: string) => {
    const row = rows.get(id);
    const node = nodes.get(id);
    if (row && node) {
      const focused = document.activeElement instanceof HTMLElement ? document.activeElement.dataset.toggle : undefined;
      render(node, row);
      if (focused) {
        const replacement = Array.from(node.querySelectorAll<HTMLElement>("[data-toggle]"))
          .find((button) => button.dataset.toggle === focused);
        replacement?.focus({ preventScroll: true });
      }
    }
  };

  root.addEventListener("click", (event) => {
    const target = (event.target as Element).closest<HTMLElement>("[data-toggle], [data-action]");
    if (!target) return;
    if (target.dataset.toggle) {
      const key = target.dataset.toggle;
      if (!flipped.delete(key)) flipped.add(key);
      // A step inside a finished run belongs to the run's row.
      const outer = target.closest<HTMLElement>("#rows > [data-row-id]")?.dataset.rowId;
      if (outer) rerender(outer);
      return;
    }
    const data = target.dataset;
    switch (data.action) {
      case "copy": {
        const row = rows.get(data.id ?? "");
        const text = row && "copy" in row ? row.copy : undefined;
        if (text) post({ type: "copy", text });
        break;
      }
      case "copy-code":
        post({ type: "copy", text: target.closest(".code")?.querySelector("code")?.textContent ?? "" });
        break;
      case "open-thread":
        post({ type: "openThread", id: data.id! });
        return;
      case "stop-thread":
        post({ type: "stopThread", id: data.id! });
        return;
      case "decide":
        post({ type: "decide", thread: data.thread!, request: data.request!, action: Number(data.index) });
        return;
      case "meeting":
        post({ type: "showMeeting", id: data.id!, rect: rectOf(target) });
        return;
      case "reference":
        post({ type: "showReference", id: data.id!, rect: rectOf(target) });
        return;
      default:
        return;
    }
    // Copy feedback: the check stays briefly, then the button returns to its icon.
    target.replaceChildren(svg("check"));
    target.setAttribute("aria-label", strings.copied);
    setTimeout(() => {
      target.replaceChildren(svg("copy"));
      target.setAttribute("aria-label", strings.copy);
    }, 1500);
  });

  window.addEventListener("scroll", () => {
    following = atBottom();
  }, { passive: true });
  // The panel resizing or an image loading keeps the latest message in view while following.
  new ResizeObserver(() => { if (following) scrollToBottom(); }).observe(root);

  setInterval(() => {
    if (document.visibilityState !== "visible") return;
    for (const node of root.querySelectorAll<HTMLElement>("[data-started]")) {
      node.textContent = elapsedText(Number(node.dataset.started), node.dataset.template);
    }
  }, 1000);

  const visibleAnchor = () => {
    for (const child of root.children) {
      const bounds = child.getBoundingClientRect();
      if (bounds.bottom > 0 && bounds.top < window.innerHeight) return { element: child, top: bounds.top };
    }
    return undefined;
  };

  const apply = (update: ChatUpdate) => {
    const keepsBottom = !update.scrollToTop && (update.reset || following);
    // Earlier messages arrive above the reading position; keep the row being read where it is.
    const anchor = keepsBottom ? undefined : visibleAnchor();
    strings = update.strings;
    locale = update.locale;
    linkBaseURL = update.linkBaseURL;
    document.documentElement.lang = update.language;
    if (update.reset) {
      root.replaceChildren();
      nodes.clear();
      rows.clear();
      flipped.clear();
    }
    document.documentElement.style.setProperty("--base", `${update.baseSize}px`);
    document.documentElement.style.setProperty("--max-width", update.maxWidth);
    for (const row of update.rows) {
      const previous = rows.get(row.id);
      let node = nodes.get(row.id);
      if (!node || rows.get(row.id)?.kind !== row.kind) {
        node?.remove();
        node = element("div");
        nodes.set(row.id, node);
      }
      rows.set(row.id, row);
      render(node, row, true, previous);
    }
    const kept = new Set(update.order);
    for (const id of rows.keys()) if (!kept.has(id)) rows.delete(id);
    reconcile(container, nodes, update.order);
    if (update.scrollToTop) {
      scroller.scrollTop = 0;
      following = false;
    } else if (keepsBottom) {
      scrollToBottom();
      following = true;
    } else if (anchor?.element.isConnected) {
      scroller.scrollTop += anchor.element.getBoundingClientRect().top - anchor.top;
    }
    // Report after the frame that shows this update. A hidden page draws no frames, so report right away.
    if (document.visibilityState === "visible") requestAnimationFrame(() => post({ type: "presented", seq: update.seq }));
    else post({ type: "presented", seq: update.seq });
  };

  (window as unknown as { dahliaChat: { apply: typeof apply } }).dahliaChat = { apply };
  post({ type: "ready" });
}

if (typeof document !== "undefined") {
  const root = document.getElementById("rows");
  if (root) install(root);
}
