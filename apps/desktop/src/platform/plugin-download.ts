import { mkdtemp, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { PluginSource } from "../contract/chat-plugins";
import { npmRegistry } from "../contract/pi-launch";
import { readPluginPackage } from "./plugin-resources";

const failed = "プラグインを取得できませんでした。取得先、バージョン、接続を確認してください。";

export async function downloadPackage(bun: string, directory: string, source: PluginSource, registry: string, signal: AbortSignal) {
  const env = {HOME:directory, PATH:"/usr/bin:/bin", TMPDIR:directory, GIT_CONFIG_NOSYSTEM:"1", GIT_CONFIG_GLOBAL:"/dev/null",
    GIT_ALLOW_PROTOCOL:"https", GIT_TERMINAL_PROMPT:"0", BUN_INSTALL_CACHE_DIR:join(directory,"cache")};
  async function run(command:string[]) {
    signal.throwIfAborted();
    const task = Bun.spawn(command, {cwd:directory, env, signal, stdin:"ignore", stdout:"ignore", stderr:"ignore"});
    if (await task.exited !== 0) throw new Error(failed);
  }
  if (source.kind === "git") {
    const root = join(directory, "package");
    await run(["/usr/bin/git", "init", "--quiet", root]);
    await run(["/usr/bin/git", "-C", root, "fetch", "--depth=1", "--no-tags", "--no-recurse-submodules", source.url, source.ref ?? "HEAD"]);
    await run(["/usr/bin/git", "-C", root, "checkout", "--detach", "FETCH_HEAD"]);
    return root;
  }
  const manifest = {name:"dahlia-plugin-preview", private:true, dependencies:{[source.name]:source.version}, trustedDependencies:[]};
  await writeFile(join(directory,"package.json"), JSON.stringify(manifest), {mode:0o600, flag:"wx"});
  await run([bun, "install", "--production", "--ignore-scripts", "--no-progress", "--no-save", "--no-cache",
    ...(registry ? [`--registry=${npmRegistry(registry)}`] : [])]);
  return join(directory,"node_modules",source.name);
}

export function pluginDownloader(bun:string, registry:()=>string) {
  return async (source:PluginSource, cancellation:AbortSignal) => {
    const signal = AbortSignal.any([cancellation, AbortSignal.timeout(120_000)]);
    const directory = await mkdtemp(join(tmpdir(),"dahlia-plugin-"));
    try {
      const root = await downloadPackage(bun, directory, source, registry(), signal);
      signal.throwIfAborted();
      const contents = await readPluginPackage(root, signal);
      if (source.kind === "npm" && contents.name !== source.name) throw new Error(failed);
      return contents;
    } catch (error) {
      if (signal.aborted) throw new Error("プラグインの取得を中止しました。時間をおいて再試行してください。");
      if (error instanceof Error && /^(?:スキル|このパッケージ|プラグイン)/.test(error.message)) throw error;
      throw new Error(failed);
    } finally { await rm(directory, {recursive:true, force:true}); }
  };
}
