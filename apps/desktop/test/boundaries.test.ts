import { test, expect } from "bun:test";
import ts from "typescript";
import { relative, resolve, dirname } from "node:path";

const src = resolve(import.meta.dir, "../src");
const shared = resolve(src, "../lib/components/ui");
const windows = ["main/index.ts", "main/panel.ts", "main/canvas.ts", "main/agent-views.ts", "main/chat-windows.ts"];
const allowed: Record<string, string[]> = {
  contract: [],
  storage: ["contract", "bun:sqlite", "node:fs", "node:path", "document-core", "hermes-guard"],
  platform: ["contract", "node:fs/promises", "node:os", "node:path", "node:net", "canvas-check"],
  main: ["contract", "platform", "storage", "electrobun/bun", "node:os", "node:path"],
  renderer: ["contract", "ui", "electrobun/view", "solid-js", "@solidjs/web"],
  ui: ["contract", "solid-js", "@solidjs/web", "@lucide/solid", "shared-ui", "document-core"],
};

test("desktop controls do not opt into native hover help", async () => {
  const found: string[] = [];
  for (const file of new Bun.Glob("{ui,renderer}/**/*.tsx").scanSync(src)) {
    const source = await Bun.file(resolve(src, file)).text();
    if (!source.includes("title")) continue;
    const tree = ts.createSourceFile(file, source, ts.ScriptTarget.Latest, true);
    function visit(node: ts.Node) {
      if ((ts.isJsxOpeningElement(node) || ts.isJsxSelfClosingElement(node)) &&
          /^[a-z]/.test(node.tagName.getText()) && node.attributes.properties.some(attribute =>
            ts.isJsxAttribute(attribute) && attribute.name.getText() === "title")) {
        found.push(`${file}:${tree.getLineAndCharacterOfPosition(node.getStart()).line + 1}`);
      }
      ts.forEachChild(node, visit);
    }
    visit(tree);
  }
  expect(found).toEqual([]);
});

test("main features select storage capabilities instead of depending on the full Store",async()=>{
  const found:string[]=[];
  for (const file of new Bun.Glob("main/**/*.ts").scanSync(src)) {
    if (file==="main/index.ts") continue;
    const source=await Bun.file(resolve(src,file)).text();
    if (!source.includes("storage/store")) continue;
    const tree=ts.createSourceFile(file,source,ts.ScriptTarget.Latest,true);
    const names=new Set<string>();
    for (const statement of tree.statements) {
      if (!ts.isImportDeclaration(statement) || !ts.isStringLiteral(statement.moduleSpecifier) ||
          !statement.moduleSpecifier.text.endsWith("/storage/store")) continue;
      const bindings=statement.importClause?.namedBindings;
      if (!bindings || !ts.isNamedImports(bindings)) continue;
      for (const item of bindings.elements) if ((item.propertyName ?? item.name).text==="Store") names.add(item.name.text);
    }
    function visit(node:ts.Node) {
      if (ts.isTypeReferenceNode(node) && names.has(node.typeName.getText())) {
        const parent=node.parent;
        if (!(ts.isTypeReferenceNode(parent) && parent.typeName.getText()==="Pick" && parent.typeArguments?.[0]===node) &&
            !ts.isIndexedAccessTypeNode(parent)) found.push(`${file}:${tree.getLineAndCharacterOfPosition(node.getStart()).line+1}`);
      }
      ts.forEachChild(node,visit);
    }
    visit(tree);
  }
  expect(found).toEqual([]);
});

test("desktop imports respect the dependency graph, including type imports", async () => {
  const graph = new Map<string, string[]>();
  for (const file of new Bun.Glob("**/*.{ts,tsx}").scanSync(src)) {
    const layer = file.split("/")[0]!;
    const dependencies: string[] = [];
    graph.set(file.replace(/\.tsx?$/, ""), dependencies);
    expect(allowed).toHaveProperty(layer);
    const source = await Bun.file(resolve(src, file)).text();
    for (const { fileName } of ts.preProcessFile(source, true, true).importedFiles) {
      let target = fileName;
      if (target === "bun:ffi") {
        expect(["platform/updates.ts", "platform/window-controls.ts"]).toContain(file);
        continue;
      }
      if (target === "electrobun/bun") {
        expect([...windows, "main/tray.ts"]).toContain(file);
      }
      if (fileName.startsWith(".")) {
        const path = resolve(src, dirname(file), fileName);
        if (file==="platform/pi-resources.ts" && [resolve(src,"../pi/databricks-models.json"),resolve(src,"../pi/package.json")].includes(path)) continue;
        const dependency = relative(src, path).replace(/\.tsx?$/, "");
        dependencies.push(dependency);
        if (file.startsWith("ui/settings/") && dependency === "contract/api") expect(file).toBe("ui/settings/Settings.tsx");
        if (dependency.startsWith("ui/settings/") && !file.startsWith("ui/settings/")) {
          expect(dependency).toBe("ui/settings/Settings");
        }
        if (dependency === "contract/api" && layer !== "ui" && layer !== "renderer") expect(windows).toContain(file);
        if (dependency === "platform/pi" && layer !== "platform") expect(file).toBe("main/index.ts");
        target = path === resolve(shared,"../../content-surface/canvas-check") && file==="platform/canvas-worker.ts" ? "canvas-check"
          : path === resolve(src,"../pi/pi-hermes-skills/guard") ? "hermes-guard"
          : path === resolve(shared,"../../documents/core") ? "document-core"
          : path.startsWith(shared + "/") || ["screens/ChatMarkdown","screens/mermaid.worker?worker&inline","documents/editor","documents/editor.css"].some(name=>path===resolve(shared,"../..",name))
          ? "shared-ui" : relative(src, path).split("/")[0]!;
        if (target === layer) continue;
      }
      if (file==="storage/summary-links.ts" && ["mdast-util-from-markdown","mdast-util-gfm","micromark-extension-gfm"].includes(target)) continue;
      if (file==="platform/summary-drive.ts" && ["mdast-util-from-markdown","mdast-util-gfm","micromark-extension-gfm","mdast-util-to-hast"].includes(target)) continue;
      if (file==="platform/claude.ts" && ["@anthropic-ai/claude-agent-sdk","@modelcontextprotocol/sdk/types.js"].includes(target)) continue;
      if (file==="platform/mcp-client.ts" && /^@modelcontextprotocol\/sdk\/client\/(index|stdio|streamableHttp)\.js$/.test(target)) continue;
      if (file==="platform/dahlia.ts" && /^@modelcontextprotocol\/sdk\/(server\/(index|stdio)|types)\.js$/.test(target)) continue;
      expect(allowed[layer], file + " → " + fileName).toContain(target);
    }
  }
  const visited = new Set<string>();
  function visit(file: string, stack: string[]) {
    if (stack.includes(file)) throw new Error(`Circular import: ${[...stack, file].join(" → ")}`);
    if (visited.has(file)) return;
    for (const dependency of graph.get(file) ?? []) visit(dependency, [...stack, file]);
    visited.add(file);
  }
  for (const file of graph.keys()) visit(file, []);
});
