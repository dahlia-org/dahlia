import { scanContent } from "../../../../../packages/pi-shared/pi-hermes-skills/guard";
import { packagePath, type PackageFiles } from "../../contract/agent-packages";
import { decodeDefinition, encodeDefinition, invalid } from "./definition";

function relativeFiles(entries: PackageFiles) {
  const manifests = [...entries.keys()].filter(name => /^[^/]+\/agent\.json$/.test(name));
  const prefix = entries.has("agent.json") ? "" : manifests.length === 1 ? manifests[0].slice(0, -"agent.json".length) : undefined;
  if (prefix === undefined || entries.size > 257) throw invalid();
  const files: PackageFiles = new Map();
  const names = new Set<string>();
  let remaining = 16_777_216;
  for (const [full, data] of entries) {
    const path = full.slice(prefix.length);
    const name = path.normalize("NFC").toLowerCase();
    if (!full.startsWith(prefix) || !packagePath(full) || names.has(name) || data.length > 4_194_304) throw invalid();
    names.add(name);
    if (path !== "agent.json") remaining -= data.length;
    if (remaining < 0) throw invalid();
    files.set(path, data);
  }
  return files;
}

export function parsePackage(entries: PackageFiles) {
  const files = relativeFiles(entries);
  const definition = decodeDefinition(files.get("agent.json")!);
  files.set("agent.json", encodeDefinition(definition));
  const decoder = new TextDecoder("utf-8", {fatal:true});
  if (!files.has("SOUL.md")) throw invalid();
  const soul = decoder.decode(files.get("SOUL.md"));
  const assets: string[] = [];
  for (const [path, data] of files) {
    if (path === "agent.json" || path === "SOUL.md") continue;
    if (!path.startsWith("views/") && !definition.skills.some(skill => path.startsWith(`skills/${skill}/`))) throw invalid();
    assets.push(path);
    if (/\.md$/i.test(path)) decoder.decode(data);
  }
  for (const view of definition.views) {
    if (view.path.startsWith("work/")) continue;
    if (view.command ? !assets.some(path => path.startsWith(`${view.path}/`)) : !files.has(view.path)) throw invalid();
  }
  const skills = definition.skills.map(name => {
    const body = decoder.decode(files.get(`skills/${name}/SKILL.md`));
    const header = /^---\r?\n([\s\S]*?)\r?\n---\r?\n/.exec(body)?.[1];
    if (!header || /^name:\s*['"]?([a-z0-9_-]+)['"]?\s*$/m.exec(header)?.[1] !== name || !/^description:\s*\S/m.test(header)) throw invalid();
    scanContent(body);
    return body;
  }).join("\n\n");
  if (skills.length > 64000) throw new Error("スキルの手順が合計64,000文字を超えます。");
  return {files, definition, soul, assets, skills};
}

export type ParsedPackage = ReturnType<typeof parsePackage>;
