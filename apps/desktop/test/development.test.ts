import { expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { copyViews } from "../dev/views";

test("live updates replace entrypoints, keep loaded assets and skip the Canvas runtime for CSS", async () => {
  const root = mkdtempSync(join(tmpdir(), "dahlia-views-"));
  const source = join(root, "views");
  const target = join(root, "app");
  try {
    await Bun.write(`${source}/index.html`, "old.js");
    await Bun.write(`${source}/assets/old.js`, "loaded");
    await Bun.write(`${source}/canvas/viewer.css`, "original");
    copyViews(source, target, true);
    await Bun.write(`${source}/index.html`, "new.css");
    await Bun.write(`${source}/assets/new.css`, "updated");
    await Bun.write(`${source}/canvas/viewer.css`, "changed");
    copyViews(source, target, false);
    expect(await Bun.file(`${target}/index.html`).text()).toBe("new.css");
    expect(await Bun.file(`${target}/assets/new.css`).text()).toBe("updated");
    expect(await Bun.file(`${target}/canvas/viewer.css`).text()).toBe("original");
    await Bun.write(`${source}/index.html`, "new.js");
    await Bun.write(`${source}/assets/new.js`, "next");
    rmSync(`${source}/assets/old.js`);
    copyViews(source, target, true);
    expect(await Bun.file(`${target}/index.html`).text()).toBe("new.js");
    expect(await Bun.file(`${target}/assets/new.js`).text()).toBe("next");
    expect(await Bun.file(`${target}/assets/old.js`).text()).toBe("loaded");
    expect(await Bun.file(`${target}/canvas/viewer.css`).text()).toBe("changed");
  } finally {
    rmSync(root, {recursive:true, force:true});
  }
});
