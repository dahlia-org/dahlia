import { $ } from "bun";
import { copyFileSync, mkdirSync, readFileSync, renameSync, statSync } from "node:fs";
import { join, resolve } from "node:path";

const cacheDir = join(import.meta.dir, ".build/native");
const media = {directory: "desktop-native", name: "DahliaNative", vendor: "DahliaAEC3"};
const search = {directory: "desktop-search", name: "DahliaSearch", vendor: "DahliaLindera"};
export const nativeHelper = join(cacheDir, media.name);
export const searchHelper = join(cacheDir, search.name);
export const fixtureHelper = resolve(import.meta.dir, "../desktop-native/.build/synthetic/debug/DahliaNative");

function nativeInputs(packageDir: string, vendor: string) {
  const hash = new Bun.CryptoHasher("sha256");
  hash.update(JSON.stringify([process.arch, process.env.DEVELOPER_DIR, process.env.SDKROOT, process.env.TOOLCHAINS]));
  for (const [directory, pattern] of [[packageDir, "Sources/**/*"], [resolve(packageDir, "../../Vendor"), `${vendor}.xcframework/**/*`]]) {
    const files = new Bun.Glob(pattern).scanSync({ cwd: directory, followSymlinks: true, throwErrorOnBrokenSymlink: true });
    const manifest = ["Package.swift"];
    if (directory === packageDir && statSync(join(directory, "Package.resolved"), {throwIfNoEntry: false})) manifest.push("Package.resolved");
    for (const file of [...manifest, ...files].sort()) {
      const content = readFileSync(join(directory, file));
      hash.update(JSON.stringify([file, content.length]));
      hash.update(content);
    }
  }
  return hash.digest("hex");
}

function signature(inputs: string, path: string) {
  const stat = statSync(path, { throwIfNoEntry: false });
  if (!stat?.isFile() || !(stat.mode & 0o111)) return;
  return new Bun.CryptoHasher("sha256").update(inputs).update(readFileSync(path)).digest("hex");
}

async function prepare({directory, name, vendor}: typeof media) {
  const packageDir = resolve(import.meta.dir, "..", directory);
  const executable = join(cacheDir, name);
  const inputs = nativeInputs(packageDir, vendor);
  const stamp = Bun.file(`${executable}.inputs`);
  if (!Bun.argv.includes("--force") && await stamp.exists() && await stamp.text() === signature(inputs, executable)) {
    console.log(`Reusing ${name}`);
    return;
  }
  await $`swift build --package-path ${packageDir}`;
  mkdirSync(cacheDir, {recursive:true});
  const temporary = `${executable}.${process.pid}`;
  copyFileSync(join(packageDir, ".build/debug", name), temporary);
  const built = signature(inputs, temporary);
  if (!built) throw new Error(`${name} is not executable`);
  renameSync(temporary, executable);
  await Bun.write(stamp, built);
}

if (import.meta.main) {
  await prepare(media);
  await prepare(search);
}
