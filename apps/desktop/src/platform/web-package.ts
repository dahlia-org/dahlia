import { lstat, mkdir, mkdtemp, realpath, rename, rm } from "node:fs/promises";
import { join } from "node:path";
import { webPackage } from "../contract/web-access";
import { downloadPackage } from "./plugin-download";

const invalid = "Web ツールのファイルを確認できません。取り除いて追加し直してください。";

async function entryPoint(modules:string) {
  const folder = join(modules,webPackage.name);
  const manifest = join(folder,"package.json");
  const entry = join(folder,"dist/mcp-cli.js");
  for (const path of [manifest,entry]) {
    if (await realpath(path) !== path || !(await lstat(path)).isFile()) throw new Error(invalid);
  }
  const metadata = await Bun.file(manifest).json();
  if (metadata.name !== webPackage.name || metadata.version !== webPackage.version) throw new Error(invalid);
  return entry;
}

export function webPackageManager(bun:string, directory:string, registry:()=>string) {
  const npm = join(directory,"npm");
  const modules = join(npm,"node_modules");
  async function checkDirectory() {
    if (!(await lstat(npm)).isDirectory()) throw new Error(invalid);
  }
  async function installed() {
    try {
      await checkDirectory();
      if (!(await lstat(modules)).isDirectory()) throw new Error(invalid);
      return true;
    }
    catch (error) {
      if ((error as NodeJS.ErrnoException).code === "ENOENT") return false;
      throw new Error(invalid);
    }
  }
  async function install(cancellation:AbortSignal) {
    const signal = AbortSignal.any([cancellation,AbortSignal.timeout(120_000)]);
    cancellation.throwIfAborted();
    await mkdir(npm,{recursive:true,mode:0o700});
    await checkDirectory();
    const staging = await mkdtemp(join(directory,".web-install-"));
    try {
      await downloadPackage(bun,staging,{kind:"npm",...webPackage},registry(),signal);
      const staged = join(await realpath(staging),"node_modules");
      await entryPoint(staged);
      await checkDirectory();
      signal.throwIfAborted();
      await rename(staged,modules);
    } catch {
      if (signal.aborted) throw new Error("Web ツールの追加を中止しました。");
      throw new Error("Web ツールを取得できません。接続と npm レジストリを確認してください。");
    } finally { await rm(staging,{recursive:true,force:true}); }
  }
  async function entry() {
    try { return await entryPoint(join(await realpath(directory),"npm/node_modules")); }
    catch { throw new Error(invalid); }
  }
  async function remove() {
    await checkDirectory();
    const previous = join(directory,`.web-remove-${crypto.randomUUID()}`);
    await rename(modules,previous);
    await rm(previous,{recursive:true,force:true});
  }
  return {installed,install,remove,entry};
}
