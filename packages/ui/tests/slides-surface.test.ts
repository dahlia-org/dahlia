import { describe, expect, it, vi } from "vitest";
import * as compiler from "@mats16/kumu/compile";
import { nextIndex } from "../src/content-surface/slides";
import { checkPage, compileSlides, deckInput, withoutBrokenLinks } from "../src/content-surface/slides-deck";

vi.mock("@mats16/kumu/compile", { spy: true });

const A = "page_01kbn0000000000000000000a0";
const B = "page_01kbn0000000000000000000b0";

describe("slides surface", () => {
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

  it("keeps links to pages in the deck and turns the others into their text", () => {
    expect(withoutBrokenLinks(`[to a](#${A}) [gone](#${B}) [web](https://e.com)`, new Set([A]))).toBe(`[to a](#${A}) gone [web](https://e.com)`);
  });

  it("builds pages with page links, and shows a page that cannot be built as its error", async () => {
    const bodies = new Map<string, unknown>([
      [A, { title: "次のページへ", body: [{ type: "text", text: `[詳しく](#${B})`, backgroundColor: "PANEL" }] }],
      [B, { title: "壊れたページ", body: [{ type: "nope" }] }],
    ]);
    const compiled = await compileSlides({ title: "t", header: { theme: "white" }, order: [A, B], bodies });
    expect(compiled.scene?.pages).toHaveLength(2);
    expect([...compiled.failed.keys()]).toEqual([B]);
  });

  it("shows a page in Dahlia 2.0.3's notation as kumu's error, which names the new key", async () => {
    const compiled = await compileSlides({ title: "t", header: { theme: "navy" }, order: [A], bodies: new Map([[A, { title: "旧い形", body: [{ type: "card", head: "a", text: "b" }] }]]) });
    expect(compiled.scene?.pages).toHaveLength(1);
    expect(compiled.failed.get(A)).toMatch(/Unknown key head .*title/);
  });

  it("keeps Dahlia 2.1.4 page sources intact when rendering diagnostics", async () => {
    const bodies = new Map<string, unknown>([
      [A, { title: "Overview", body: [{ type: "card", title: "A", fill: "CARD" }] }],
      [B, { title: "Sources", source: "Meeting", body: [{ type: "text", text: "B" }] }],
    ]);
    const original = structuredClone(bodies);
    const compiled = await compileSlides({ title: "Deck", header: {}, order: [A, B], bodies });
    expect(compiled.scene?.pages).toHaveLength(2);
    expect(compiled.failed.get(A)).toContain("fill");
    expect(compiled.failed.get(B)).toContain("source");
    expect(bodies).toEqual(original);
  });

  it("keeps legacy fragment labels visible without hiding valid pages", async () => {
    const body = { title: "Legacy link", body: [{ type: "text", text: "[Summary](#summary)" }] };
    const compiled = await compileSlides({ title: "t", header: {}, order: [A, B], bodies: new Map([[A, body], [B, { title: "Valid", body: [] }]]) });
    expect(compiled.scene?.pages).toHaveLength(2);
    expect(compiled.failed.size).toBe(0);
    expect(body.body[0]!.text).toBe("[Summary](#summary)");
  });

  it("recovers a single invalid page without individually recompiling valid pages", async () => {
    const compile = vi.mocked(compiler.compileDeck);
    compile.mockClear();
    try {
      const compiled = await compileSlides({ title: "t", header: {}, order: [A, B], bodies: new Map<string, unknown>([
        [A, { title: "Valid", body: [{ type: "card", title: "Content" }] }],
        [B, { title: "Invalid", body: [{ type: "card", head: "old" }] }],
      ]) });
      expect(compiled.scene?.pages).toHaveLength(2);
      expect([...compiled.failed.keys()]).toEqual([B]);
      expect(compile).toHaveBeenCalledTimes(2);
    } finally {
      compile.mockClear();
    }
  });

  it("isolates every invalid page in a large deck while keeping valid pages", async () => {
    const order = Array.from({ length: 200 }, (_, i) => `page_${i.toString().padStart(26, "0")}`);
    const bodies = new Map(order.map((id, i) => [id, i % 2 ? { title: "Valid" } : { title: "Invalid", body: [{ type: "card", head: "old" }] }]));
    const compiled = await compileSlides({ title: "t", header: {}, order, bodies });
    expect(compiled.scene?.pages).toHaveLength(200);
    expect(compiled.failed.size).toBe(100);
  });

  it("checks one page as kumu builds it", async () => {
    expect(await checkPage({}, { title: "ok", body: [{ type: "text", text: `[x](#${B})` }] })).toBeNull();
    expect(await checkPage({}, { title: "bad", body: [{ type: "card", text: "x", fill: "BLUE" }] })).toMatch(/^page\.body\[0\].*Unknown key fill/);
  });

  it("keeps code, escaped links, and notes literal while removing only broken markup links", async () => {
    const link = `[sample](#${B})`;
    const body = { title: "Examples", speakerNotes: link, body: [
      { type: "code", code: link },
      { type: "code", json: { text: link, kind: "page" } },
      { type: "text", text: `${link} **${link}** \`${link}\` \\[sample](#${B})` },
    ] };
    const input = deckInput({ title: "t", header: {}, order: [A], bodies: new Map([[A, body]]) });
    const page = JSON.parse(input.files[`${A}.json`]!) as typeof body;
    expect(page.body[0]!.code).toBe(link);
    expect(page.body[1]!.json?.text).toBe(link);
    expect(page.speakerNotes).toBe(link);
    expect(page.body[2]!.text).toBe(`sample **sample** \`${link}\` \\[sample](#${B})`);
    expect(body.body[0]!.code).toBe(link);
    expect(await checkPage({}, body)).toBeNull();
  });

  it("compiles asset image placeholders in every image field without changing the source or hiding other pages", async () => {
    const asset = "asset:gcp/bigquery.png";
    const body = { title: "Assets", background: { src: asset }, body: [
      { type: "image", src: asset, h: 1 },
      { type: "card", title: "Card", image: asset, text: "x" },
      { type: "list", items: [{ text: "Item", image: asset }] },
    ] };
    expect(await checkPage({}, body)).toBeNull();
    const compiled = await compileSlides({ title: "t", header: {}, order: [A, B], bodies: new Map<string, unknown>([[A, body], [B, { title: "Valid" }]]) });
    expect(compiled.scene?.pages).toHaveLength(2);
    expect([...compiled.failed.keys()]).toEqual([]);
    expect(body.background.src).toBe(asset);
  });

  it("handles links in nested areas, flow nodes and edge labels", () => {
    const link = `[sample](#${B})`;
    const body = { title: "Regions", areas: { image: [{ type: "stack", items: [
      { type: "text", text: link },
      { type: "flow", nodes: [{ id: "a", text: link }], edges: [{ from: "a", to: "a", label: link }] },
    ] }] } };
    const input = deckInput({ title: "t", header: {}, order: [A], bodies: new Map([[A, body]]) });
    const page = JSON.parse(input.files[`${A}.json`]!) as typeof body;
    expect(page.areas.image[0]!.items[0]!.text).toBe("sample");
    expect(page.areas.image[0]!.items[1]!.nodes?.[0]?.text).toBe("sample");
    expect(page.areas.image[0]!.items[1]!.edges?.[0]?.label).toBe("sample");
    expect(body.areas.image[0]!.items[0]!.text).toBe(link);
  });

  it("preserves kumu's plain strings while rewriting only its Markdown fields", async () => {
    const link = `[sample](#${B})`;
    const body = { title: link, kicker: link, lead: link, takeaway: { text: link, subtitle: link }, body: [
      { type: "card", title: link, text: "Details" },
      { type: "card", items: [{ title: link, text: "Details" }] },
      { type: "list", items: [{ title: link, text: "Details" }] },
    ] };
    const input = deckInput({ title: "t", header: {}, order: [A], bodies: new Map([[A, body]]) });
    expect(JSON.parse(input.files[`${A}.json`]!) as unknown).toEqual({ ...body, apiVersion: "slides/v1", kind: "page" });
    expect(await checkPage({}, body)).toBeNull();
  });

  it("turns every allowed image scheme into the same placeholder before kumu sees it", async () => {
    for (const src of ["http://example.com/a.svg", "https://example.com/a.png", "HTTPS://example.com/a.png", "Http://example.com/a.png", "asset:gcp/a.png", "ASSET:gcp/a.png"]) {
      const body = { title: "Image", body: [{ type: "image", src, h: 2 }] };
      expect(await checkPage({}, body), src).toBeNull();
      const input = deckInput({ title: "t", header: {}, order: [A], bodies: new Map([[A, body]]) });
      expect((JSON.parse(input.files[`${A}.json`]!) as typeof body).body[0]!.src).toBe("https://dahlia.invalid/slide-image-placeholder");
      expect(body.body[0]!.src).toBe(src);
    }
  });
});
