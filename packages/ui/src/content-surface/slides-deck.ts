// Builds a kumu deck from Dahlia's stored slides: the window and the app's validator (JavaScriptCore) share it.
import { compileDeck, type Compiled, type Diagnostic } from "@mats16/kumu/compile";

export type SlidesHeader = { theme?: unknown; authorNotes?: unknown };
export type SlidesSource = { title: string; header: SlidesHeader; order: string[]; bodies: Map<string, unknown> };

const API_VERSION = "slides/v1";

// A link to a page not in the deck stops kumu, but Dahlia reports such links instead of rejecting them.
const MARKUP = /\\([\\*`[\]<{}])|\*\*\*(.+?)\*\*\*|\*\*(.+?)\*\*|\{(\d+(?:\.\d+)?):(.+?)\}|`([^`]+)`|\[([^\]]+)\]\(((?:[^()\s]|\([^()\s]*\))+)\)|<br>/g;

export function withoutBrokenLinks(text: string, pages: ReadonlySet<string>): string {
  return text.replace(MARKUP, (run: string, _escape: string, accent: string, bold: string, size: string, sized: string, _code: string, label: string, url: string) => {
    if (url?.startsWith("#") && !pages.has(url.slice(1))) return label;
    if (accent) return `***${withoutBrokenLinks(accent, pages)}***`;
    if (bold) return `**${withoutBrokenLinks(bold, pages)}**`;
    if (sized) return `{${size}:${withoutBrokenLinks(sized, pages)}}`;
    return run;
  });
}

const object = (value: unknown): value is Record<string, unknown> => typeof value === "object" && value !== null && !Array.isArray(value);
// Every supported image draws as a frame. Keep source resolution out of kumu, including its case-sensitive URL/file checks.
const image = (value: unknown): unknown => typeof value === "string" && /^(?:https?:\/\/|asset:)/i.test(value) ? "https://dahlia.invalid/slide-image-placeholder" : value;

function richText(value: unknown, pages: ReadonlySet<string>): unknown {
  if (typeof value === "string") return withoutBrokenLinks(value, pages);
  if (Array.isArray(value)) return value.map((item) => richText(item, pages));
  if (!object(value)) return value;
  const result = { ...value };
  for (const key of ["text", "label"]) if (key in result) result[key] = richText(result[key], pages);
  if ("image" in result) result.image = image(result.image);
  return result;
}

/** Only markup fields contain links; code, notes, IDs and URLs stay literal. Mirrors SlidesNotation.remappingPageLinks. */
function pageInput(value: unknown, pages: ReadonlySet<string>): unknown {
  if (!object(value)) return value;
  const result = { ...value }, type = result.type ?? "page";
  let keys: string[];
  switch (type) {
    case "page": case "blank": keys = ["source"]; break;
    case "text": case "tag": keys = ["text"]; break;
    case "card": keys = ["text", "items"]; break;
    case "arrow": keys = ["label"]; break;
    case "list": keys = ["items"]; break;
    case "table": keys = ["rows"]; break;
    case "flow": keys = ["nodes", "edges"]; break;
    default: keys = [];
  }
  for (const key of keys) if (key in result) result[key] = richText(result[key], pages);
  if (type === "image") result.src = image(result.src);
  if (type === "card" && "image" in result) result.image = image(result.image);
  if (object(result.background)) result.background = { ...result.background, src: image(result.background.src) };
  const children = typeof type === "string" && ["row", "stack", "grid", "frame"].includes(type) ? "items" : "body";
  if (Array.isArray(result[children])) result[children] = result[children].map((item) => pageInput(item, pages));
  if (object(result.areas)) result.areas = Object.fromEntries(Object.entries(result.areas).map(([name, items]) => [name, Array.isArray(items) ? items.map((item) => pageInput(item, pages)) : items]));
  return result;
}

const pageFile = (body: unknown, pages: ReadonlySet<string>): string =>
  JSON.stringify({ ...(pageInput(body, pages) as object), apiVersion: API_VERSION, kind: "page" });

/** Each page is the file `<page id>.json`, so `#page_…` links resolve to it by its file name. */
export function deckInput(source: SlidesSource, replaced: ReadonlyMap<string, unknown> = new Map()) {
  const known = new Set(source.order);
  const files: Record<string, string> = {};
  for (const id of source.order) files[`${id}.json`] = pageFile(replaced.get(id) ?? source.bodies.get(id) ?? {}, known);
  const deck: Record<string, unknown> = { apiVersion: API_VERSION, kind: "deck", name: source.title, pages: source.order.map((id) => `${id}.json`) };
  if (typeof source.header.theme === "string") deck.theme = source.header.theme;
  if (source.header.authorNotes !== undefined) deck.authorNotes = source.header.authorNotes;
  return { deck, files };
}

const pageOf = (d: Diagnostic): string | undefined => /^\/?(page_[0-9a-z]{26})\.json$/.exec(d.file ?? "")?.[1];

/** A page that cannot be built shows its error instead, so one bad page does not hide the rest of the deck. */
export async function compileSlides(source: SlidesSource): Promise<Compiled & { failed: Map<string, string> }> {
  const failed = new Map<string, string>();
  const compile = async () => {
    const replaced = new Map([...failed].map(([id, message]) => [id, { title: "このページを描けません", body: [{ type: "text", text: message.replace(/[\\*`[\]<{}]/g, "\\$&") }] }]));
    const { deck, files } = deckInput(source, replaced);
    return compileDeck(deck, { copyright: "", files });
  };
  let compiled = await compile();
  const pageError = () => compiled.diagnostics.find((d) => d.severity === "error" && pageOf(d));
  const first = !compiled.presentation && pageError();
  if (first) {
    failed.set(pageOf(first)!, first.message);
    compiled = await compile();
    const next = !compiled.presentation && pageError();
    if (next && !failed.has(pageOf(next)!)) {
      // More than one bad page: inspect each remaining page once, then build the diagnostic deck.
      for (const id of source.order) {
        if (failed.has(id)) continue;
        const error = await checkPage(source.header, source.bodies.get(id) ?? {});
        if (error) failed.set(id, error);
      }
      compiled = await compile();
    }
  }
  return { ...compiled, failed };
}

/** Checks one page as kumu builds it; the app runs this in JavaScriptCore before saving. Returns the error or null. */
export async function checkPage(header: SlidesHeader, page: unknown): Promise<string | null> {
  const id = "page_00000000000000000000000000";
  const { deck, files } = deckInput({ title: "check", header, order: [id], bodies: new Map([[id, page]]) });
  files[`${id}.json`] = pageFile(page, new Set());
  const compiled = await compileDeck(deck, { copyright: "", files });
  if (compiled.presentation) return null;
  const error = compiled.diagnostics.find((d) => d.severity === "error");
  return error ? error.message.replaceAll(`${id}.json`, "page") : "the page cannot be built";
}
