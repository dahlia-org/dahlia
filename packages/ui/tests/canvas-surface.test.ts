import { describe, expect, it } from "vitest";
import { htmlDocument, inline, paragraphs } from "../src/content-surface/canvas";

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

  it("puts a policy that blocks every load before the html", () => {
    expect(htmlDocument("<img src=x>")).toMatch(/^<meta http-equiv="Content-Security-Policy" content="default-src 'none';.*<img src=x>$/);
  });
});
