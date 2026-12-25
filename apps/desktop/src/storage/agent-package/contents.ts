import { scanContent } from "../../../../../packages/pi-shared/pi-hermes-skills/guard";
import { botManifests, orcaManifest, packagePath, type BotInput, type PackageFiles, type UnsupportedPart } from "../../contract/agent-packages";
import { decodeDefinition, encodeDefinition, invalid } from "./definition";
import { fromOrca } from "./orca-bot";

const manifest = (path: string) => botManifests.some(name => name === path);

function relativeFiles(entries: PackageFiles) {
  const roots = new Set<string>();
  for (const full of entries.keys()) for (const name of botManifests) {
    if (full === name) roots.add("");
    else if (full.endsWith(`/${name}`) && full.split("/").length === name.split("/").length + 1) roots.add(full.slice(0, -name.length));
  }
  const prefix = roots.has("") ? "" : roots.size === 1 ? [...roots][0] : undefined;
  if (prefix === undefined || entries.size > 257) throw invalid();
  const files: PackageFiles = new Map();
  const names = new Set<string>();
  let remaining = 16_777_216;
  for (const [full, data] of entries) {
    const path = full.slice(prefix.length);
    const name = path.normalize("NFC").toLowerCase();
    if (!full.startsWith(prefix) || !packagePath(full) || names.has(name) || data.length > 4_194_304) throw invalid();
    names.add(name);
    if (!manifest(path)) remaining -= data.length;
    if (remaining < 0) throw invalid();
    files.set(path, data);
  }
  return files;
}

/** Any accepted definition as Dahlia's `bot.json`; an Orca package is converted and its unused parts listed. */
function canonical(source: BotInput): {files:PackageFiles; unsupported:UnsupportedPart[]; note?:string} {
  const standalone = "json" in source;
  const files = standalone ? new Map([["bot.json", source.json]]) : relativeFiles(source);
  const [path, other] = botManifests.filter(name => files.has(name));
  if (!path || other) throw invalid();
  const data = files.get(path)!;
  let input: Record<string, unknown>;
  try {
    if (data.length > 262144) throw invalid();
    input = JSON.parse(new TextDecoder("utf-8", {fatal:true}).decode(data));
  } catch { throw invalid(); }
  if (!input || typeof input !== "object" || Array.isArray(input)) throw invalid();
  if (path === orcaManifest || input.schemaVersion === 1) return fromOrca(input, files, path);
  return {files, unsupported:[]};
}

export function parsePackage(entries: BotInput) {
  const {files, unsupported, note} = canonical(entries);
  const definition = decodeDefinition(files.get("bot.json")!);
  if ("json" in entries) {
    files.set("SOUL.md", new Uint8Array());
    unsupported.push({part:"missing", name:"SOUL.md"});
    for (const skill of definition.skills) unsupported.push({part:"missing", name:`skills/${skill}/SKILL.md`});
    definition.skills = [];
    definition.views = definition.views.filter(view => {
      if (view.path.startsWith("work/")) return true;
      unsupported.push({part:"missing", name:view.path});
      return false;
    });
  }
  files.set("bot.json", encodeDefinition(definition));
  const decoder = new TextDecoder("utf-8", {fatal:true});
  if (!files.has("SOUL.md")) throw invalid();
  const soul = decoder.decode(files.get("SOUL.md"));
  const assets: string[] = [];
  for (const [path, data] of files) {
    if (path === "bot.json" || path === "SOUL.md") continue;
    if (!path.startsWith("views/") && !definition.skills.some(skill => path.startsWith(`skills/${skill}/`))) throw invalid();
    if (path.startsWith("skills/") && !/^skills\/[^/]+\/SKILL\.md$/.test(path) && data.length > 1_048_576) throw invalid();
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
  return {files, definition, soul, assets, skills, unsupported, note};
}

export type ParsedPackage = ReturnType<typeof parsePackage>;
