import { constants, link, lstat, mkdtemp, open, opendir, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { basename, dirname, join } from "node:path";
import { botManifests, packagePath, type BotInput, type PackageFiles } from "../contract/agent-packages";

const invalid = () => new Error("Bot パッケージの形式、容量、アクセス権を確認してください。");
export const archiveLimit = 25_165_824;

async function readRegular(path: string, limit: number) {
  const before = await lstat(path, {bigint:true});
  if (!before.isFile() || before.nlink !== 1n || before.size > limit) throw invalid();
  const file = await open(path, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
  try {
    const current = await file.stat({bigint:true});
    if (current.ino !== before.ino || current.dev !== before.dev || current.ctimeNs !== before.ctimeNs) throw invalid();
    const data = Buffer.alloc(Number(before.size));
    let offset = 0;
    while (offset < data.length) {
      const {bytesRead} = await file.read(data, offset, data.length - offset, offset);
      if (!bytesRead) throw invalid();
      offset += bytesRead;
    }
    if ((await file.stat({bigint:true})).ctimeNs !== before.ctimeNs) throw invalid();
    return data;
  } finally { await file.close(); }
}

export async function collectPackageFiles(root: string, paths: string[], exporting = false): Promise<PackageFiles> {
  const files: PackageFiles = new Map();
  let remaining = 17_039_360;
  let entries = 0;
  async function visit(path: string) {
    if (++entries > 1024 || (path && !packagePath(path))) throw invalid();
    const target = join(root, path);
    const info = await lstat(target);
    if (!info.isDirectory()) {
      if (files.has(path)) return;
      if (files.size >= 257) throw invalid();
      const data = await readRegular(target, Math.min(remaining, 4_194_304));
      remaining -= data.length;
      files.set(path, data);
      return;
    }
    const folder = await opendir(target);
    for await (const {name} of folder) {
      if (name === ".DS_Store" || name === "__MACOSX" || name.startsWith("._") || (exporting && name === "node_modules")) continue;
      await visit(path ? `${path}/${name}` : name);
    }
    const after = await lstat(target);
    if (after.ino !== info.ino || after.dev !== info.dev || after.ctimeMs !== info.ctimeMs) throw invalid();
  }
  const parents = new Map<string, string>();
  async function identity(path: string) {
    const info = await lstat(path, {bigint:true});
    if (!info.isDirectory()) throw invalid();
    return `${info.dev}:${info.ino}:${info.ctimeNs}`;
  }
  parents.set(root, await identity(root));
  for (const path of paths) {
    if (path && !packagePath(path)) throw invalid();
    let parent = root;
    for (const component of path.split("/").slice(0,-1)) {
      parent = join(parent, component);
      if (!parents.has(parent)) parents.set(parent, await identity(parent));
    }
    await visit(path);
  }
  for (const [path, before] of parents) if (await identity(path) !== before) throw invalid();
  return files;
}

async function withArchive<Result>(helper: string, run: (path: string, invoke: (input?: string) => Promise<string>) => Promise<Result>) {
  const cwd = await mkdtemp(join(tmpdir(), "dahlia-agent-"));
  try {
    return await run(join(cwd, "agent.tar.gz"), async input => {
      const child = Bun.spawn([helper, input ? "pack-agent" : "unpack-agent"], {
        cwd, stdin:input ? new Blob([input]) : "ignore", stdout:"pipe", stderr:"ignore", signal:AbortSignal.timeout(30_000),
      });
      const [status, output] = await Promise.all([child.exited, new Response(child.stdout).text()]);
      if (status !== 0) throw invalid();
      return output;
    });
  } finally { await rm(cwd, {recursive:true, force:true}); }
}

export async function readAgentPackage(helper: string, source: string): Promise<BotInput> {
  if ((await lstat(source)).isDirectory()) {
    const found = await Promise.all(botManifests.map(name => lstat(join(source, name)).then(info => info.isFile(), () => false)));
    if (!found.includes(true)) throw invalid();
    return collectPackageFiles(source, [""]);
  }
  if (basename(source).toLowerCase() === "agent.json") throw invalid();
  return decodePackage(helper, await readRegular(source, archiveLimit));
}

/** A `.tar.gz` package, or a standalone definition JSON read as `bot.json`. */
export async function decodePackage(helper: string, data: Uint8Array): Promise<BotInput> {
  if (data[0] !== 0x1f || data[1] !== 0x8b) {
    if (data.length > 262144 || !new TextDecoder().decode(data.subarray(0, 64)).trimStart().startsWith("{")) throw invalid();
    return {json:data};
  }
  return withArchive(helper, async (path, invoke) => {
    await writeFile(path, data, {flag:"wx", mode:0o600});
    const entries: Record<string, string> = JSON.parse(await invoke());
    return new Map(Object.entries(entries).map(([name, body]) => [name, Buffer.from(body, "base64")]));
  });
}

export async function writeAgentPackage(helper: string, destination: string, files: PackageFiles) {
  await withArchive(helper, async (path, invoke) => {
    const entries = Array.from(files, ([name, body]) => [name, Buffer.from(body).toString("base64")]);
    await invoke(JSON.stringify(Object.fromEntries(entries)));
    const data = await readRegular(path, archiveLimit);
    const staging = await mkdtemp(join(dirname(destination), ".dahlia-export-"));
    try {
      const complete = join(staging, "agent.tar.gz");
      await writeFile(complete, data, {flag:"wx", mode:0o600});
      await link(complete, destination);
    } catch (error) {
      if ((error as NodeJS.ErrnoException).code === "EEXIST") throw new Error("同名のファイルがあります。別のフォルダを選択してください。");
      throw error;
    } finally { await rm(staging, {recursive:true, force:true}); }
  });
}
