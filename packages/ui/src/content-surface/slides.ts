// The slides window: kumu's viewer (controls at the bottom left, clicks and swipes turn pages) with the fonts and icons bundled in the app.
import { createRenderer, mountViewer, type Viewer } from "@mats16/kumu/viewer";
import { loadAssets } from "./kumu-assets";
import { compileSlides, type SlidesHeader } from "./slides-deck";

export type SlidesUpdate = { reset: boolean; title: string; header: SlidesHeader; order: string[]; pages: { id: string; body: unknown }[] };

/** Where the shown page goes after an update: by its ID, the same index if it was deleted, or the new end when following. */
export function nextIndex(previous: string[], index: number, next: string[], reset: boolean): number {
  if (reset || next.length === 0) return 0;
  const current = previous[index];
  const appended = next.length > previous.length && previous.every((id, position) => next[position] === id);
  if (index === previous.length - 1 && current !== undefined && appended) return next.length - 1;
  const kept = current === undefined ? -1 : next.indexOf(current);
  return kept >= 0 ? kept : Math.min(index, next.length - 1);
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
  const assets = loadAssets().then(createRenderer);
  const onPage = (index: number, count: number) => post({ type: "page", index, count });
  const empty = (text: string) => {
    viewer?.destroy();
    viewer = null;
    root.replaceChildren(Object.assign(document.createElement("div"), { className: "empty", textContent: text }));
    onPage(0, 0);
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
      const renderer = await assets;
      if (current !== generation) return;
      if (!order.length || !compiled.scene) return empty(compiled.diagnostics.find((d) => d.severity === "error")?.message ?? "ページがありません");
      const input = { deck: compiled.scene, diagnostics: compiled.diagnostics };
      if (viewer) viewer.update(input);
      else viewer = mountViewer(root, input, { renderer, start: index, syncHash: false, onPage });
      viewer.show(index);
    },
  };
  post({ type: "ready" });
}

if (typeof document !== "undefined") {
  const root = document.getElementById("deck");
  if (root) install(root);
}
