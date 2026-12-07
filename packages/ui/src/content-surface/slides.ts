// The slides window: kumu's viewer (controls at the bottom left, clicks and swipes turn pages) with the fonts and icons bundled in the app.
import { createRenderer, mountViewer, type Viewer } from "@mats16/kumu/viewer";
import { compileSlides, type SlidesHeader } from "./slides-deck";

export type SlidesUpdate = { reset: boolean; title: string; header: SlidesHeader; order: string[]; pages: { id: string; body: unknown }[] };

/** The fonts kumu measures and draws with; the app serves them from its bundle, so kumu never fetches Google Fonts. */
export const FONTS = [["Noto Sans JP", 400, "NotoSansJP-400"], ["Noto Sans JP", 700, "NotoSansJP-700"], ["Cascadia Mono", 400, "CascadiaMono-400"], ["Cascadia Mono", 700, "CascadiaMono-700"]] as const;

/** Where the shown page goes after an update: by its ID, the same index if it was deleted, or the new end when following. */
export function nextIndex(previous: string[], index: number, next: string[], reset: boolean): number {
  if (reset || next.length === 0) return 0;
  const current = previous[index];
  const appended = next.length > previous.length && previous.every((id, position) => next[position] === id);
  if (index === previous.length - 1 && current !== undefined && appended) return next.length - 1;
  const kept = current === undefined ? -1 : next.indexOf(current);
  return kept >= 0 ? kept : Math.min(index, next.length - 1);
}

// kumu asks for an Iconify icon as a PNG of api.iconify.design (through wsrv.nl, for Google Slides).
const ICONIFY = /^https:\/\/api\.iconify\.design\/tabler\/([a-z0-9-]+)\.svg\?color=%23([0-9A-Fa-f]{6})$/;

/** The bundled Tabler icon for kumu's icon URL, as an SVG data URL in its color; null for anything else (drawn as a frame). */
export function iconURL(ref: string, icons: Readonly<Record<string, string>>): string | null {
  const inner = ref.startsWith("https://wsrv.nl/?") ? new URL(ref).searchParams.get("url") : null;
  const match = inner ? ICONIFY.exec(inner) : null;
  const body = match && Object.hasOwn(icons, match[1]!) ? icons[match[1]!]! : null;
  if (!match || body === null) return null;
  const svg = `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="24" height="24">${body.replaceAll("currentColor", `#${match[2]!}`)}</svg>`;
  return `data:image/svg+xml,${encodeURIComponent(svg)}`;
}

function post(message: { type: "ready" } | { type: "page"; index: number; count: number }): void {
  (window as unknown as { webkit?: { messageHandlers?: { slides?: { postMessage(value: unknown): void } } } })
    .webkit?.messageHandlers?.slides?.postMessage(message);
}

export function install(root: HTMLElement): void {
  let order: string[] = [];
  const bodies = new Map<string, unknown>();
  let viewer: Viewer | null = null;
  let generation = 0;
  for (const [family, weight, file] of FONTS) document.fonts.add(new FontFace(family, `url(dahlia-slides://file/${file}.woff2)`, { weight: String(weight) }));
  let icons: Record<string, string> = {};
  const iconsLoaded = fetch("dahlia-slides://file/slides-icons.json").then(async (response) => { icons = (await response.json()) as Record<string, string>; }, () => {});
  // Images are not loaded yet (URL and asset: images draw as frames).
  const renderer = createRenderer({ resolveImage: (ref) => iconURL(ref, icons), webFonts: false });
  let reported = "";
  const report = () => {
    const index = viewer?.page ?? 0, count = viewer ? order.length : 0;
    if (reported === `${index}/${count}`) return;
    reported = `${index}/${count}`;
    post({ type: "page", index, count });
  };
  // shortcut: kumu's viewer reports a turned page only by replacing the #pN hash; use its callback once kumu has one.
  const replaceState = history.replaceState.bind(history);
  history.replaceState = (...args: Parameters<History["replaceState"]>) => { replaceState(...args); if (viewer) report(); };
  const empty = (text: string) => {
    viewer?.destroy();
    viewer = null;
    root.replaceChildren(Object.assign(document.createElement("div"), { className: "empty", textContent: text }));
    report();
  };
  const go = (target: number) => { if (viewer && target >= 0 && target < order.length) viewer.show(target); };
  (window as unknown as { dahliaSlides: { apply(update: SlidesUpdate): Promise<void>; go(index: number): void } }).dahliaSlides = {
    go,
    async apply(update) {
      if (update.reset) bodies.clear();
      for (const { id, body } of update.pages) bodies.set(id, body);
      for (const id of [...bodies.keys()]) if (!update.order.includes(id)) bodies.delete(id);
      const index = nextIndex(order, viewer?.page ?? 0, update.order, update.reset);
      order = update.order;
      const current = ++generation;
      const compiled = await compileSlides({ title: update.title, header: update.header, order, bodies });
      await iconsLoaded;
      if (current !== generation) return;
      if (!order.length || !compiled.presentation) return empty(compiled.diagnostics.find((d) => d.severity === "error")?.message ?? "ページがありません");
      if (viewer) viewer.update(compiled.presentation);
      else viewer = mountViewer(root, compiled.presentation, { renderer, start: index });
      viewer.show(index);
      report();
    },
  };
  // Links to other pages are #pN; turn the page here instead of navigating the document.
  document.addEventListener("click", (event) => {
    const href = (event.target as Element | null)?.closest?.("a")?.getAttribute("href");
    const target = href && /^#p(\d+)$/.exec(href);
    if (!target) return;
    event.preventDefault();
    go(Number(target[1]) - 1);
  });
  post({ type: "ready" });
}

if (typeof document !== "undefined") {
  const root = document.getElementById("deck");
  if (root) install(root);
}
