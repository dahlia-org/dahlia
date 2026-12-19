import assert from "node:assert/strict";
import { readFileSync, readdirSync } from "node:fs";
import { test } from "node:test";
import { learningTools } from "../../Sources/Dahlia/PiExtension/learning-tools.ts";
import { settingsToolSchemas } from "../../Sources/Dahlia/PiExtension/settings-tools.ts";
import { threadTools } from "../../Sources/Dahlia/PiExtension/thread-tools.ts";

test("Pi file tools and the native sandbox protect the same agent home files", () => {
  const native = readFileSync(new URL("../../Sources/DahliaAI/AgentHome.swift", import.meta.url), "utf8");
  const extension = readFileSync(new URL("../../Sources/Dahlia/PiExtension/dahlia.ts", import.meta.url), "utf8");
  const files = (source: string, pattern: RegExp) => {
    const match = source.match(pattern);
    assert.ok(match, "agent file ownership list must exist");
    return (JSON.parse(match[1]) as string[]).map((name) => name.toLowerCase()).sort();
  };
  assert.deepEqual(files(extension, /const protectedAgentFiles = (\[[^\]]*\])/), files(native, /protectedFiles = (\[[^\]]*\])/));
});

test("Pi's native bridge methods match the Swift registry in both directions", () => {
  const registry = readFileSync(new URL("../../Sources/DahliaAI/PiBridgeRegistry.swift", import.meta.url), "utf8")
    .split("package enum Domain:")[0];
  const native = new Set<string>();
  for (const line of registry.matchAll(/^    case (.+)$/gm)) {
    for (const entry of line[1].matchAll(/(\w+)(?:\s*=\s*"([^"]+)")?/g)) native.add(entry[2] ?? entry[1]);
  }
  assert.ok(native.size > 0, "Swift registry must contain wire methods");

  const directory = new URL("../../Sources/Dahlia/PiExtension/", import.meta.url);
  const extension = new Set<string>();
  for (const name of readdirSync(directory).filter((name) => name.endsWith(".ts"))) {
    const source = readFileSync(new URL(name, directory), "utf8");
    for (const call of source.matchAll(/\bbridge\([^,]+,\s*["']([^"']+)["']/g)) extension.add(call[1]);
  }
  // These registrars forward a schema's name dynamically. settings_set uses prepare/commit;
  // skill_optimize uses the optimizerInput/optimizerResult workflow rather than a same-named native method.
  for (const tool of [...threadTools, ...settingsToolSchemas]) {
    if (tool.name !== "settings_set") extension.add(tool.name);
  }
  for (const name of learningTools) if (name !== "skill_optimize") extension.add(name);
  assert.deepEqual([...extension].sort(), [...native].sort());
});
