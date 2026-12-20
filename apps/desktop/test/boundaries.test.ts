import { test, expect } from "bun:test";
import ts from "typescript";
import { relative, resolve, dirname } from "node:path";

const src = resolve(import.meta.dir, "../src");
const shared = resolve(src, "../../../packages/ui/src/components/ui");
const allowed: Record<string, string[]> = {
  contract: [],
  storage: ["contract", "bun:sqlite", "node:fs", "node:path"],
  platform: ["contract", "node:fs/promises", "node:os", "node:path"],
  main: ["contract", "platform", "storage", "electrobun/bun", "node:os", "node:path"],
  renderer: ["contract", "ui", "electrobun/view", "react-dom/client"],
  ui: ["contract", "react", "lucide-react", "shared-ui"],
};

test("desktop imports respect the dependency graph, including type imports", async () => {
  for (const file of new Bun.Glob("**/*.{ts,tsx}").scanSync(src)) {
    const layer = file.split("/")[0]!;
    expect(allowed).toHaveProperty(layer);
    const source = await Bun.file(resolve(src, file)).text();
    for (const { fileName } of ts.preProcessFile(source, true, true).importedFiles) {
      let target = fileName;
      if (fileName.startsWith(".")) {
        const path = resolve(src, dirname(file), fileName);
        target = path.startsWith(shared + "/") ? "shared-ui" : relative(src, path).split("/")[0]!;
        if (target === layer) continue;
      }
      expect(allowed[layer], file + " → " + fileName).toContain(target);
    }
  }
});
