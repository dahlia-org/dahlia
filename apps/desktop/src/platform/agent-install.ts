import { lstat, mkdir, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { packagePath, type PackageFiles } from "../contract/agent-packages";

export async function installPackageHome(root: string, files: PackageFiles, commit: (id:string) => string) {
  const parent = join(root, "agents");
  await mkdir(parent, {recursive:true, mode:0o700});
  const original = await lstat(parent, {bigint:true});
  if (!original.isDirectory()) throw new Error("Agent ホームの場所を確認してください。");
  const id = crypto.randomUUID();
  const home = join(parent, id);
  await mkdir(home, {mode:0o700});
  const created = await lstat(home, {bigint:true});
  async function ownsHome() {
    const current = await lstat(parent, {bigint:true});
    if (current.dev !== original.dev || current.ino !== original.ino) return false;
    const info = await lstat(home, {bigint:true});
    return info.isDirectory() && info.dev === created.dev && info.ino === created.ino;
  }
  try {
    const directories = new Set<string>();
    for (const [path, data] of files) {
      if (!packagePath(path) || !/^(?:SOUL\.md$|agent\.json$|views\/|skills\/)/.test(path)) throw new Error("パッケージのパスを確認してください。");
      let folder = home;
      for (const part of path.split("/").slice(0,-1)) {
        folder = join(folder, part);
        if (!directories.has(folder)) {
          await mkdir(folder, {mode:0o700});
          directories.add(folder);
        } else if (!(await lstat(folder)).isDirectory()) throw new Error("Agent ホームの場所を確認してください。");
      }
      await writeFile(join(home, path), data, {flag:"wx", mode:0o600});
    }
    if (!await ownsHome()) throw new Error("Agent ホームの場所を確認してください。");
    return commit(id);
  } catch (error) {
    if (await ownsHome()) await rm(home, {recursive:true});
    throw error;
  }
}
