import { execFileSync } from "node:child_process";
import { $ } from "bun";
import { copyFileSync, cpSync, existsSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, renameSync, rmSync, statSync } from "node:fs";
import { homedir } from "node:os";
import { join, resolve } from "node:path";

const cacheDir = join(import.meta.dir, ".build/native");
const media = {directory: "desktop-native", name: "DahliaNative", vendor: "DahliaAEC3"};
const search = {directory: "desktop-search", name: "DahliaSearch", vendor: "DahliaLindera"};
export const nativeHelper = join(cacheDir, media.name);
export const searchHelper = join(cacheDir, search.name);
export const fixtureHelper = resolve(import.meta.dir, "../desktop-native/.build/synthetic/debug/DahliaNative");

function readInputs(operation: () => string, retry: boolean) {
  try {
    return operation();
  } catch (error) {
    if (retry && (error as NodeJS.ErrnoException).code === "ENOENT") return undefined;
    throw error;
  }
}

function toolIdentity(path: string) {
  const { size, mtimeNs } = statSync(path, { bigint: true });
  return [path, realpathSync(path), size.toString(), mtimeNs.toString()];
}

function toolchain() {
  const swift = Bun.which("swift");
  if (!swift) throw new Error("Swift is required to build the desktop helpers");
  const tools = [toolIdentity(swift)];
  const override = process.env.SWIFT_EXEC;
  const compiler = Bun.which(override || "swiftc");
  if (override && !compiler) throw new Error(`Cannot find Swift compiler specified by SWIFT_EXEC: ${override}`);
  if (compiler) tools.push(toolIdentity(compiler));
  if (process.platform === "darwin") {
    const xcrun = (...args: string[]) => execFileSync("/usr/bin/xcrun", args, { encoding: "utf8" }).trim();
    tools.push(toolIdentity(xcrun("--find", "swiftc")), [xcrun("--show-sdk-path"), xcrun("--show-sdk-build-version")]);
  }
  return tools;
}

function nativeInputs(packageDir: string, vendor: string) {
  const hash = new Bun.CryptoHasher("sha256");
  hash.update(JSON.stringify(["release-snapshot-v1", toolchain(), process.arch, process.env.DEVELOPER_DIR, process.env.SDKROOT, process.env.TOOLCHAINS]));
  for (const [directory, pattern] of [[packageDir, "Sources/**/*"], [resolve(packageDir, "../desktop/Vendor"), `${vendor}.xcframework/**/*`]]) {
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

async function buildSnapshot(helper: typeof media, packageDir: string, inputs: string, temporary: string, retry: boolean) {
  const root = mkdtempSync(join(cacheDir, "build-"));
  try {
    const snapshot = join(root, "apps", helper.directory);
    mkdirSync(snapshot, { recursive: true });
    const copied = readInputs(() => {
      // SwiftPM resolves both binary targets in the local Vendor package.
      for (const file of ["Package.swift", "Package.resolved", "Sources", "Tests",
        "../desktop/Vendor/Package.swift", "../desktop/Vendor/DahliaAEC3.xcframework", "../desktop/Vendor/DahliaLindera.xcframework"]) {
        const source = join(packageDir, file);
        if (existsSync(source)) cpSync(source, join(snapshot, file), { recursive: true, dereference: true });
      }
      return nativeInputs(snapshot, helper.vendor);
    }, retry);
    if (copied !== inputs) return false;
    await $`swift build --package-path ${snapshot} -c release`;
    if (readInputs(() => nativeInputs(packageDir, helper.vendor), retry) !== inputs) return false;
    copyFileSync(join(snapshot, ".build/release", helper.name), temporary);
    return true;
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}

async function prepare(helper: typeof media, retry = true): Promise<void> {
  const {directory, name, vendor} = helper;
  const packageDir = resolve(import.meta.dir, "..", directory);
  const executable = join(cacheDir, name);
  const inputs = readInputs(() => nativeInputs(packageDir, vendor), retry);
  if (!inputs) return prepare(helper, false);
  const stamp = Bun.file(`${executable}.inputs`);
  const force = Bun.argv.includes("--force");
  const sharedDir = join(homedir(), "Library/Caches/Dahlia/desktop-native", name);
  const shared = join(sharedDir, inputs);
  const temporary = `${executable}.${process.pid}`;
  mkdirSync(cacheDir, { recursive: true });

  const sharedStamp = Bun.file(`${shared}.inputs`);
  const local = !force && await stamp.exists() ? await stamp.text() : undefined;
  let built = local && local === signature(inputs, executable) ? local : undefined;
  if (built) {
    console.log(`Reusing ${name}`);
    if (await sharedStamp.exists()) return;
  } else {
    if (!force && await sharedStamp.exists()) {
      try {
        copyFileSync(shared, temporary);
        const expected = await sharedStamp.text();
        if (signature(inputs, temporary) === expected) built = expected;
      } catch (error) {
        console.warn(`Cannot restore ${name} from shared cache`, error);
      }
    }
    const restored = !!built;
    if (!built) {
      rmSync(temporary, { force: true });
      if (!await buildSnapshot(helper, packageDir, inputs, temporary, retry)) {
        if (retry) return prepare(helper, false);
        throw new Error(`${name} inputs changed during both builds. Retry when edits are finished.`);
      }
      built = signature(inputs, temporary);
      if (!built) throw new Error(`${name} is not executable`);
    }
    renameSync(temporary, executable);
    await Bun.write(stamp, built);
    if (restored) {
      console.log(`Reusing ${name} from shared cache`);
      return;
    }
  }
  try {
    mkdirSync(sharedDir, { recursive: true });
    const staging = `${shared}.${process.pid}`;
    copyFileSync(executable, staging);
    renameSync(staging, shared);
    await Bun.write(sharedStamp, built);
  } catch (error) {
    console.warn(`Cannot cache ${name} for other worktrees`, error);
  }
}

if (import.meta.main) {
  await prepare(media);
  await prepare(search);
}
