import { execFileSync } from "node:child_process";
import { createRequire } from "node:module";
import { readFileSync, writeFileSync, existsSync, readdirSync } from "node:fs";
import { dirname, resolve, join } from "node:path";
import assert from "node:assert/strict";

const require = createRequire(import.meta.url);
const root = resolve(import.meta.dirname, "..");
const output = resolve(root, "../../apps/macos/Sources/Dahlia/Resources/Documents");
execFileSync(process.execPath, [require.resolve("tsup/dist/cli-default.js"), "--config", "tsup.documents.config.ts"], { cwd: root, stdio: "inherit" });
const metadata = JSON.parse(readFileSync(join(root, "dist/documents/metafile-iife.json"), "utf8"));
const packages = new Map();
for (const input of Object.keys(metadata.inputs).filter((name) => name.includes("node_modules/"))) {
  let folder = dirname(resolve(root, input));
  while (!existsSync(join(folder, "package.json"))) {
    assert.notEqual(folder, dirname(folder), `Package missing for ${input}`);
    folder = dirname(folder);
  }
  const pkg = JSON.parse(readFileSync(join(folder, "package.json"), "utf8"));
  const licenses = readdirSync(folder).filter((name) => /^licen[cs]e(?:[.-]|$)/i.test(name));
  assert(licenses.length > 0, `Bundled dependency ${pkg.name} has no license file`);
  packages.set(`${pkg.name}@${pkg.version}`, licenses.sort().map((name) => readFileSync(join(folder, name), "utf8").trim()).join("\n\n"));
}
// kumu's published bundle already contains BudouX, whose npm package ships no license file (licenses/ keeps it).
const inside = { "@mats16/kumu@0.3.2": ["budoux@0.9.3"] };
for (const [bundle, names] of Object.entries(inside)) {
  if (!packages.has(bundle)) continue;
  for (const name of names) packages.set(name, readFileSync(join(root, "licenses", `${name.replace("@", "-")}.txt`), "utf8").trim());
}
const bundled = [...packages.keys()].find((name) => name.startsWith("@mats16/kumu@"));
assert(!bundled || inside[bundled], `List the packages bundled inside ${bundled} (its THIRD_PARTY_LICENSES.md) in document-assets.mjs`);
const files = new Map(["document-core.global.js", "document-editor.global.js", "transcript-surface.global.js", "canvas-surface.global.js", "canvas-icons.global.js", "chat-surface.global.js", "slides-surface.global.js"].map((name) => [join(output, name), readFileSync(join(root, "dist/documents", name), "utf8")]));
// Lucide's canonical icon names (one module per name, aliases included) for the Swift validator of canvas/v1 `icon` keys.
const lucide = join(dirname(require.resolve("lucide")), "../esm/icons");
const iconNames = readdirSync(lucide).filter((name) => name.endsWith(".mjs")).map((name) => name.slice(0, -4)).sort();
const { icons } = await import("lucide");
const pascal = (name) => name.split("-").map((part) => part[0].toUpperCase() + part.slice(1)).join("");
for (const name of iconNames) assert(icons[pascal(name)], `Lucide has no icon data for ${name}`);
// The slides page checks for the app's validator, which runs in JavaScriptCore from DahliaRuntimeSupport.
files.set(resolve(root, "../../apps/macos/Sources/DahliaRuntimeSupport/Resources/slides-check.global.js"), readFileSync(join(root, "dist/documents/slides-check.global.js"), "utf8"));
files.set(resolve(root, "../../apps/macos/Sources/DahliaRuntimeSupport/Resources/CanvasIcons.json"), JSON.stringify(iconNames) + "\n");
// The slides page draws Iconify's Tabler set from the bundle (kumu would fetch it from api.iconify.design); Swift checks the names.
const tablerFolder = dirname(require.resolve("@iconify-json/tabler/icons.json"));
const tabler = JSON.parse(readFileSync(join(tablerFolder, "icons.json"), "utf8"));
const tablerInfo = JSON.parse(readFileSync(join(tablerFolder, "info.json"), "utf8"));
assert(tabler.width === 24 && tabler.height === 24, "Tabler icons are 24 × 24");
const tablerBodies = Object.fromEntries(Object.entries(tabler.icons).map(([name, icon]) => [name, icon.body]));
for (const [name, alias] of Object.entries(tabler.aliases ?? {})) {
  assert.deepEqual(Object.keys(alias), ["parent"], `Tabler alias ${name} transforms its icon`);
  tablerBodies[name] = tablerBodies[alias.parent];
  assert(tablerBodies[name], `Tabler alias ${name} has no icon`);
}
const tablerNames = Object.keys(tablerBodies).sort();
files.set(join(output, "slides-icons.json"), JSON.stringify(Object.fromEntries(tablerNames.map((name) => [name, tablerBodies[name]]))) + "\n");
files.set(resolve(root, "../../apps/macos/Sources/DahliaRuntimeSupport/Resources/SlidesIcons.json"), JSON.stringify(tablerNames) + "\n");
const tablerPackage = JSON.parse(readFileSync(join(tablerFolder, "package.json"), "utf8"));
packages.set(`${tablerPackage.name}@${tablerPackage.version} (Tabler Icons ${tablerInfo.version})`, readFileSync(join(root, "licenses", `tabler-icons-${tablerInfo.version}.txt`), "utf8").trim());
files.set(join(output, "document-editor.css"), readFileSync(join(root, "src/documents/editor.css"), "utf8"));
files.set(join(output, "DOCUMENT-LICENSES.txt"), "Bundled Documents dependencies (generated by pnpm documents:build)\n\n" + [...packages].sort(([a], [b]) => a.localeCompare(b, "en")).map(([name, license]) => `${name}\n${"=".repeat(name.length)}\n${license}\n`).join("\n"));
for (const [path, body] of files) {
  if (process.argv.includes("--check")) assert.equal(readFileSync(path, "utf8"), body, `${path} is stale; run pnpm documents:build`);
  else writeFileSync(path, body);
}
console.log(`Verified ${files.size} Desktop resources and ${packages.size} bundled dependency licenses.`);
