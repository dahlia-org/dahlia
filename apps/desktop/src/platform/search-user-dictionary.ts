import { lstat, mkdir, readFile } from "node:fs/promises";
import { isAbsolute, join } from "node:path";
import { atomicWrite } from "./search-files";

const limit = 10 * 1024 * 1024;
const invalid = () => new Error("ユーザー辞書の形式を確認してください。");
const hash = (data: Uint8Array) => Bun.SHA256.hash(data, "hex");
const seed = "Databricks,カスタム名詞,データブリックス\n";

export async function dictionaryEntries(data: Uint8Array) {
  if (data.byteLength > limit) throw invalid();
  const text = new TextDecoder("utf-8", {fatal: true}).decode(data);
  const fields: string[] = [];
  let start = 0, quoted = false, closed = false, count = 0;
  for (let index = 0; index <= text.length; index++) {
    if (index && index % 65536 === 0) await Bun.sleep(0);
    const char = text[index];
    if (char === "\0") throw invalid();
    if (quoted) {
      if (char === '"') {
        if (text[index + 1] === '"') index++;
        else { quoted = false; closed = true; }
      }
      continue;
    }
    if (char === '"' && index === start) {
      quoted = true;
    } else if (char === "," || char === "\r" || char === "\n" || char === undefined) {
      fields.push(closed ? text.slice(start + 1, index - 1) : text.slice(start, index));
      closed = false;
      if (fields.length > 13) throw invalid();
      if (char !== ",") {
        if (fields.length !== 1 || fields[0] !== "") {
          const required = fields.length === 3 ? [0, 1, 2] : fields.length === 13 ? [0, 4, 11] : null;
          if (!required || required.some(position => !fields[position]?.trim())) throw invalid();
          count++;
        }
        fields.length = 0;
      }
      start = index + 1;
    } else if (closed || char === '"') throw invalid();
  }
  if (quoted) throw invalid();
  return count;
}

async function readCsv(path: string) {
  const stat = await lstat(path);
  if (!stat.isFile() || stat.size > limit) throw invalid();
  const data = await readFile(path);
  if (data.length > limit) throw invalid();
  return data;
}

export class UserDictionary {
  readonly path: string;
  private snapshots: string;

  constructor(directory: string) {
    this.path = join(directory, "user-dict.csv");
    this.snapshots = join(directory, "Snapshots");
  }

  async prepare() {
    await mkdir(this.snapshots, {recursive: true, mode: 0o700});
    try { await lstat(this.path); } catch (error) {
      if ((error as NodeJS.ErrnoException).code !== "ENOENT") throw error;
      await atomicWrite(this.path, seed, false);
    }
  }

  async snapshot(id: string) {
    if (!/^[a-f0-9]{64}$/.test(id)) throw invalid();
    const path = join(this.snapshots, `${id}.csv`);
    if (hash(await readCsv(path)) !== id) throw invalid();
    return path;
  }

  private async inspect(data: Uint8Array) {
    const entries = await dictionaryEntries(data);
    const user = entries ? hash(data) : null;
    if (user) {
      const path = join(this.snapshots, `${user}.csv`);
      try { await this.snapshot(user); } catch { await atomicWrite(path, data); }
    }
    return {entries, user};
  }

  async revision() {
    const stat = await lstat(this.path);
    if (!stat.isFile()) throw invalid();
    return stat.size > limit ? `${stat.size}:${stat.mtimeMs}` : hash(await readCsv(this.path));
  }

  async read() {
    await this.prepare();
    const revision = await this.revision();
    try {
      const data = await readCsv(this.path);
      if (hash(data) !== revision) throw invalid();
      return {...await this.inspect(data), revision, invalid: false};
    } catch { return {entries: 0, user: null, revision, invalid: true}; }
  }

  async replacement(source?: string) {
    if (source !== undefined && !isAbsolute(source)) throw invalid();
    const data = source ? await readCsv(source) : new Uint8Array();
    const {user} = await this.inspect(data);
    if (source && !user) throw invalid();
    return {user, save: () => atomicWrite(this.path, data)};
  }
}
