import { describe, expect, it } from "vitest";
import { markdownBlocks } from "../src/content-surface/chat-markdown";
import { applyBlocks, formatElapsed, reasoningPreview } from "../src/content-surface/chat";

function blocksContainer(initial: string[]) {
  const children = initial.map((innerHTML) => ({ innerHTML, writes: 0 }));
  const proxied = children.map((child) => new Proxy(child, {
    set(target, key, value) {
      if (key === "innerHTML") target.writes += 1;
      return Reflect.set(target, key, value);
    },
  }));
  return {
    container: {
      children: proxied,
      append: (html: string) => { proxied.push({ innerHTML: html, writes: 1 }); },
      truncate: (count: number) => { proxied.splice(count); },
    },
    html: () => proxied.map((child) => child.innerHTML),
    writes: () => proxied.map((child) => child.writes),
  };
}

describe("chat markdown", () => {
  it("splits a reply into its top-level blocks", () => {
    const blocks = markdownBlocks("# Title\n\nFirst paragraph\nsecond line\n\n- one\n- two\n\n```swift\nlet a = 1\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n");
    expect(blocks).toHaveLength(5);
    expect(blocks[0]).toContain("<h1>Title</h1>");
    expect(blocks[1]).toContain("First paragraph<br>");
    expect(blocks[2]).toContain("<ul>");
    expect(blocks[3]).toContain('<div class="code">');
    expect(blocks[3]).toContain("<span>swift</span>");
    expect(blocks[3]).toContain('data-action="copy-code"');
    expect(blocks[4]).toMatch(/^<div class="table"><table>/);
  });

  it("shows raw HTML as text and drops script links", () => {
    const html = markdownBlocks('<script>alert(1)</script>\n\n<img src=x onerror="alert(1)">\n\n[run](javascript:alert(1)) [site](https://example.com)').join("");
    expect(html).not.toContain("<script");
    expect(html).not.toContain("<img");
    expect(html).toContain("&lt;script&gt;");
    expect(html).not.toContain('href="javascript:');
    expect(html).toContain('href="https://example.com"');
  });

  it("keeps the app's own links and links bare URLs", () => {
    const html = markdownBlocks("[Canvas](dahlia://meetings/mtg_x/canvas) and https://example.com/a").join("");
    expect(html).toContain('href="dahlia://meetings/mtg_x/canvas"');
    expect(html).toContain('href="https://example.com/a"');
  });

  it("changes only the last block while a reply streams in", () => {
    const earlier = markdownBlocks("Intro paragraph.\n\nA list:\n\n- one");
    const later = markdownBlocks("Intro paragraph.\n\nA list:\n\n- one\n- two");
    expect(later.slice(0, -1)).toEqual(earlier.slice(0, -1));
    expect(later.at(-1)).not.toEqual(earlier.at(-1));
  });
});

describe("agent Markdown links", () => {
  it("resolves evidence and sibling links against the agent document", () => {
    const html = markdownBlocks("[Evidence](evidence/meeting.md) [Home](../dashboard.html) [Web](https://example.com)",
      "dahlia://agents/analyst/view/work/Accounts/Aster/README.md").join("");
    expect(html).toContain('href="dahlia://agents/analyst/view/work/Accounts/Aster/evidence/meeting.md"');
    expect(html).toContain('href="dahlia://agents/analyst/view/work/Accounts/dashboard.html"');
    expect(html).toContain('href="https://example.com/"');
    expect(markdownBlocks("[unsafe](javascript:alert%281%29)", "dahlia://agents/analyst/chat").join("")).not.toContain('href="javascript:');
  });
});

describe("chat surface", () => {
  it("rewrites only the blocks whose HTML changed and trims the rest", () => {
    const view = blocksContainer(["<p>a</p>", "<p>b</p>", "<p>c</p>"]);
    applyBlocks(view.container, ["<p>a</p>", "<p>b</p>", "<p>c</p>"], ["<p>a</p>", "<p>B</p>"]);
    expect(view.html()).toEqual(["<p>a</p>", "<p>B</p>"]);
    expect(view.writes()).toEqual([0, 1]);
    applyBlocks(view.container, ["<p>a</p>", "<p>B</p>"], ["<p>a</p>", "<p>B</p>", "<p>d</p>"]);
    expect(view.html()).toEqual(["<p>a</p>", "<p>B</p>", "<p>d</p>"]);
    expect(view.writes()).toEqual([0, 1, 1]);
  });

  it("previews a thought on one line", () => {
    expect(reasoningPreview("First line\n\nsecond line")).toBe("First line second line");
    expect(reasoningPreview("x".repeat(500))).toHaveLength(400);
  });

  it("formats elapsed time with at most two units", () => {
    expect(formatElapsed(0, "en")).toMatch(/0\s?s/);
    expect(formatElapsed(65_000, "en")).toMatch(/1\s?m.*5\s?s/);
    expect(formatElapsed(3_725_000, "en")).toMatch(/1\s?h.*2\s?m/);
    expect(formatElapsed(3_725_000, "en")).not.toMatch(/5\s?s/);
  });
});
