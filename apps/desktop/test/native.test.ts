import { expect, test } from "bun:test";
import { chmodSync, cpSync, mkdtempSync, readdirSync, rmSync, symlinkSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";

test("Bun-only builds reuse the native binary; shared sources, vendor inputs and binary changes invalidate it", async () => {
  const root = mkdtempSync(join(tmpdir(), "dahlia-native-"));
  const runner = join(root, "apps/desktop/native.ts");
  const native = join(root, "apps/desktop-native");
  const binary = join(root, "apps/desktop/.build/native/DahliaNative");
  const product = join(native, ".build/debug/DahliaNative");
  const vendor = join(root, "Vendor/DahliaAEC3.xcframework/Info.plist");
  const shared = join(root, "packages/desktop-native/Capture/Shared.swift");
  const options = { cwd: root, env: { ...process.env, HOME: root, PATH: root } };
  const run = (...args: string[]) => Bun.spawnSync([process.execPath, runner, ...args], options);
  try {
    await Bun.write(runner, Bun.file(join(import.meta.dir, "../native.ts")));
    await Bun.write(join(native, "Package.swift"), "manifest");
    await Bun.write(join(native, "Package.resolved"), "resolved");
    await Bun.write(join(native, "Sources/Main.swift"), "entry");
    await Bun.write(join(root, "apps/desktop-search/Package.swift"), "manifest");
    await Bun.write(join(root, "apps/desktop-search/Sources/Main.swift"), "entry");
    await Bun.write(shared, "one");
    symlinkSync("../../../packages/desktop-native/Capture", join(native, "Sources/Capture"), "dir");
    await Bun.write(join(root, "Vendor/Package.swift"), "vendor");
    await Bun.write(vendor, "original");
    await Bun.write(join(root, "swift"), `#!/bin/sh
set -e
case "$3" in
  */desktop-native) name=DahliaNative;;
  */desktop-search) name=DahliaSearch;;
  *) exit 1;;
esac
echo "$name" >> calls
/bin/mkdir -p "$3/.build/release"
if [ -f edit ] && [ "$name" = DahliaNative ]; then
  live=apps/desktop-native/Sources/Main.swift
  /bin/cp "$live" original
  echo changed >> "$live"
  echo transient > packages/desktop-native/Capture/Transient.swift
  /usr/bin/cmp original "$3/Sources/Main.swift"
  test -f "$3/Sources/Capture/Shared.swift"
  test ! -e "$3/Sources/Capture/Transient.swift"
  /bin/rm packages/desktop-native/Capture/Transient.swift
  if [ -f undo ]; then /bin/cp original "$live"; fi
  if [ ! -f repeat ]; then /bin/rm edit; fi
fi
echo native > "$3/.build/release/$name"
/bin/chmod +x "$3/.build/release/$name"
`);
    chmodSync(join(root, "swift"), 0o755);
    const other = join(root, "other");
    for (const dir of ["apps", "packages", "Vendor"]) {
      cpSync(join(root, dir), join(other, dir), { recursive: true, verbatimSymlinks: true });
    }
    const initial = run();
    expect(initial.exitCode, initial.stderr.toString()).toBe(0);
    const restored = Bun.spawnSync([process.execPath, join(other, "apps/desktop/native.ts")], options);
    expect(restored.exitCode, restored.stderr.toString()).toBe(0);
    expect(restored.stdout.toString().match(/from shared cache/g)).toHaveLength(2);
    expect(await Bun.file(join(other, "apps/desktop/.build/native/DahliaNative")).text()).toBe("native\n");
    await Bun.write(join(root, "apps/desktop/src/main/index.ts"), "Bun only");
    await Bun.write(product, "swift test");
    expect(run().stdout.toString()).toContain("Reusing");
    expect(await Bun.file(binary).text()).toBe("native\n");
    await Bun.write(shared, "two");
    expect(run().exitCode).toBe(0);
    await Bun.write(vendor, "updated");
    expect(run().exitCode).toBe(0);
    await Bun.write(join(root, "Vendor/DahliaLindera.xcframework/Info.plist"), "updated");
    expect(run().exitCode).toBe(0);
    await Bun.write(binary, "other build");
    expect(run().exitCode).toBe(0);
    expect(await Bun.file(binary).text()).toBe("native\n");
    const cache = join(root, "Library/Caches/Dahlia/desktop-native/DahliaNative");
    for (const file of readdirSync(cache)) {
      if (!file.endsWith(".inputs")) await Bun.write(join(cache, file), "corrupt");
    }
    chmodSync(binary, 0o644);
    expect(run().exitCode).toBe(0);
    expect(run("--force").exitCode).toBe(0);
    expect((await Bun.file(join(root, "calls")).text()).trim().split("\n")).toEqual([
      "DahliaNative", "DahliaSearch", "DahliaNative", "DahliaNative", "DahliaSearch",
      "DahliaNative", "DahliaNative", "DahliaSearch",
    ]);
    const alternate = join(root, "alternate");
    cpSync(join(root, "swift"), join(alternate, "swift"));
    const switched = Bun.spawnSync([process.execPath, runner], {
      cwd: root, env: { ...options.env, PATH: alternate },
    });
    expect(switched.exitCode, switched.stderr.toString()).toBe(0);
    expect(switched.stdout.toString()).not.toContain("Reusing");
    expect(run().stdout.toString().match(/from shared cache/g)).toHaveLength(2);
    const compiler = join(alternate, "swiftc");
    cpSync(join(root, "swift"), compiler);
    const override = (value: string) => Bun.spawnSync([process.execPath, runner], {
      cwd: root, env: { ...options.env, PATH: root + ":" + alternate, SWIFT_EXEC: value },
    });
    const named = override("swiftc");
    expect(named.exitCode, named.stderr.toString()).toBe(0);
    expect(named.stdout.toString()).not.toContain("Reusing");
    expect(override(compiler).stdout.toString().match(/Reusing/g)).toHaveLength(2);
    expect(override("missing-compiler").exitCode).not.toBe(0);
    // Simulate a rename between enumeration and the post-build read.
    const preload = join(root, "rename.ts");
    await Bun.write(preload, `
      const scan = Bun.Glob.prototype.scanSync;
      let scans = 0;
      Bun.Glob.prototype.scanSync = function* (options) {
        yield* scan.call(this, options);
        if (options.cwd.endsWith("/apps/desktop-native") && ++scans === 3) yield "Sources/Renamed.swift";
      };
    `);
    const raced = Bun.spawnSync([process.execPath, "--preload", preload, runner, "--force"], options);
    expect(raced.exitCode, raced.stderr.toString()).toBe(0);
    expect((await Bun.file(join(root, "calls")).text()).trim().split("\n").slice(-3))
      .toEqual(["DahliaNative", "DahliaNative", "DahliaSearch"]);
    const before = readdirSync(cache).length;
    await Bun.write(join(root, "edit"), "");
    await Bun.write(shared, "during build");
    expect(run().exitCode).toBe(0);
    expect(readdirSync(cache)).toHaveLength(before + 2);
    await Bun.write(join(root, "edit"), "");
    await Bun.write(join(root, "undo"), "");
    await Bun.write(join(native, "Sources/Main.swift"), "entry");
    const undo = run("--force");
    expect(undo.exitCode, undo.stderr.toString()).toBe(0);
    expect(readdirSync(cache)).toHaveLength(before + 4);
    rmSync(join(root, "undo"));
    await Bun.write(join(root, "edit"), "");
    await Bun.write(join(root, "repeat"), "");
    expect(run("--force").stderr.toString()).toContain("inputs changed during both builds");
    expect(readdirSync(cache)).toHaveLength(before + 4);
    expect(readdirSync(join(root, "apps/desktop/.build/native")).filter(file=>file.startsWith("build-"))).toEqual([]);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
}, 20_000);
