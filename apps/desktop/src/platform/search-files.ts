import { link, lstat, rename, rm, writeFile } from "node:fs/promises";

export async function atomicWrite(path: string, data: Uint8Array | string, replace = true) {
  const temporary = `${path}.${crypto.randomUUID()}`;
  try {
    await writeFile(temporary, data, {flag: "wx", mode: 0o600});
    if (replace) await rename(temporary, path);
    else await link(temporary, path).catch(error => { if (error.code !== "EEXIST") throw error; });
  } finally {
    await rm(temporary, {force: true});
  }
}

export async function isDictionary(path: string) {
  try {
    return (await lstat(path)).isDirectory() && (await lstat(`${path}/metadata.json`)).isFile();
  } catch { return false; }
}
