import { lstat, readdir, readFile } from "node:fs/promises";
import { join } from "node:path";
import { pluginName, pluginResourceLimit, pluginSizeLimit, pluginTextLimit, type PluginPackage, type PluginResource } from "../contract/chat-plugins";

const unsupported = "スキルまたはプロンプトを読み込めません。Pi パッケージの形式を確認してください。";
const oversized = "プラグインの項目数またはサイズが上限を超えています。";

async function textFile(path: string, limit: number) {
  const info = await lstat(path);
  if (!info.isFile()) throw new Error(unsupported);
  if (info.size > limit) throw new Error(oversized);
  return new TextDecoder("utf-8", {fatal:true}).decode(await readFile(path));
}

function selection(paths: unknown, folder: string) {
  const patterns = paths === undefined ? [folder] : paths;
  if (!Array.isArray(patterns) || patterns.length > 64) throw new Error(unsupported);
  const rules = patterns.map(raw => {
    if (typeof raw !== "string" || raw.length > 256) throw new Error(unsupported);
    const exclude = raw.startsWith("!");
    const path = raw.replace(/^!/, "").replace(/^\.\//, "").replace(/\/$/, "");
    if (!path || path.startsWith("/") || path.split("/").includes("..") || path.includes("\\")) throw new Error(unsupported);
    const match = new Bun.Glob(path);
    return {exclude, matches:(file:string) => match.match(file) || (file.startsWith(`${path}/`)
      && (exclude || folder === "prompts" || file.endsWith("/SKILL.md") || !file.slice(path.length+1).includes("/")))};
  });
  return (file:string) => rules.some(rule => !rule.exclude && rule.matches(file)) && !rules.some(rule => rule.exclude && rule.matches(file));
}

function resource(file: string, text: string, kind: PluginResource["kind"]): PluginResource {
  const markdown = text.replace(/\r\n?/g, "\n");
  const meta = /^---\n([\s\S]*?)\n---(?:\n|$)/.exec(markdown);
  const field = (key:string) => meta?.[1].split("\n").find(line => line.startsWith(`${key}:`))?.slice(key.length + 1).trim().replace(/^(['"])(.*)\1$/, "$2");
  const body = markdown.slice(meta?.[0].length ?? 0).trim();
  const parts = file.split("/");
  const basename = parts.pop()!.replace(/\.md$/i, "");
  const name = (kind === "skill" && field("name")) || (basename === "SKILL" ? parts.pop() : basename);
  if (!name || !/^[\p{L}\p{N}][\p{L}\p{N}._-]{0,79}$/u.test(name) || !body || body.includes("\0")) throw new Error(unsupported);
  if (body.length > pluginTextLimit) throw new Error(oversized);
  const description = (field("description") || body.split("\n",1)[0].replace(/^#+\s*/, "")).slice(0,256);
  return {kind, name, description, body};
}

export async function readPluginPackage(root: string, signal: AbortSignal): Promise<PluginPackage> {
  if (!(await lstat(root)).isDirectory()) throw new Error(unsupported);
  const manifest = JSON.parse(await textFile(join(root, "package.json"), 128 * 1024));
  const {name, version, pi} = manifest;
  if (!pluginName(name) ||
      typeof version !== "string" || !/^[\w.+-]{1,80}$/.test(version)) throw new Error(unsupported);
  const skill = selection(pi?.skills, "skills");
  const prompt = selection(pi?.prompts, "prompts");
  const resources: PluginResource[] = [];
  let scanned = 0;
  let bytes = 0;
  async function visit(folder:string, depth:number) {
    signal.throwIfAborted();
    if (depth > 16) throw new Error(oversized);
    const entries = await readdir(join(root,folder), {withFileTypes:true});
    scanned += entries.length;
    if (scanned > 10_000) throw new Error(oversized);
    for (const entry of entries) {
      signal.throwIfAborted();
      if (entry.name.startsWith(".") || entry.name === "node_modules" || entry.isSymbolicLink()) continue;
      const path = folder + entry.name;
      if (entry.isDirectory()) await visit(`${path}/`, depth + 1);
      if (!entry.isFile() || !path.endsWith(".md")) continue;
      const kind = skill(path) ? "skill" : prompt(path) ? "prompt" : undefined;
      if (!kind) continue;
      const text = await textFile(join(root, path), pluginTextLimit * 4 + 4096);
      bytes += Buffer.byteLength(text);
      if (resources.length >= pluginResourceLimit || bytes > pluginSizeLimit) throw new Error(oversized);
      const item = resource(path, text, kind);
      if (resources.some(other => other.name === item.name && other.kind === item.kind)) throw new Error(unsupported);
      resources.push(item);
    }
  }
  await visit("", 0);
  if (!resources.length) throw new Error("このパッケージには利用できるスキルやプロンプトがありません。拡張コードやテーマは読み込みません。");
  return {name, version, resources:resources.sort((left,right) => left.name.localeCompare(right.name))};
}
