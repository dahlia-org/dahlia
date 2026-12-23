import { expect, test } from "bun:test";
import { chmodSync, mkdtempSync, rmSync, symlinkSync } from "node:fs";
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
  const run = (...args: string[]) => Bun.spawnSync([process.execPath, runner, ...args], {
    cwd: root, env: { ...process.env, PATH: root },
  });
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
/bin/mkdir -p "$3/.build/debug"
echo native > "$3/.build/debug/$name"
/bin/chmod +x "$3/.build/debug/$name"
`);
    chmodSync(join(root, "swift"), 0o755);
    const initial = run();
    expect(initial.exitCode, initial.stderr.toString()).toBe(0);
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
    chmodSync(binary, 0o644);
    expect(run().exitCode).toBe(0);
    expect(run("--force").exitCode).toBe(0);
    expect((await Bun.file(join(root, "calls")).text()).trim().split("\n")).toEqual([
      "DahliaNative", "DahliaSearch", "DahliaNative", "DahliaNative", "DahliaSearch",
      "DahliaNative", "DahliaNative", "DahliaNative", "DahliaSearch",
    ]);
  } finally {
    rmSync(root, { recursive: true, force: true });
  }
});
