import { expect, test } from "bun:test";
import { existsSync, mkdirSync, readdirSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { webPackage } from "../src/contract/web-access";
import { webPackageManager } from "../src/platform/web-package";
import { LibraryFixture } from "./fixtures/library";
import { packageRegistry } from "./fixtures/package-registry";

const entry = "dist/mcp-cli.js";
const files = {[entry]:"throw new Error('The installer must not start the worker')"};

test("install only the pinned web tool, verify again on launch and keep settings on removal",async () => {
  using fixture = new LibraryFixture();
  using registry = packageRegistry(fixture.root,webPackage,files);
  const manager = webPackageManager(process.execPath,fixture.root,registry.url);
  const config = join(fixture.root,"web-search.json");
  writeFileSync(config,"{}",{mode:0o600});
  expect(await manager.installed()).toBeFalse();
  await expect(manager.install(AbortSignal.abort())).rejects.toThrow();
  expect(registry.paths).toEqual([]);
  await manager.install(new AbortController().signal);
  expect(registry.paths).toEqual([`/proxy/${webPackage.name}`,"/proxy/example.tgz"]);
  expect(await manager.installed()).toBeTrue();
  const path = await manager.entry();
  expect(path.endsWith(`/npm/node_modules/${webPackage.name}/${entry}`)).toBeTrue();
  writeFileSync(join(path,"../../package.json"),JSON.stringify({...webPackage,version:"1.0.0"}));
  await expect(manager.entry()).rejects.toThrow("ファイル");
  await manager.remove();
  expect(existsSync(config)).toBeTrue();
  expect(await manager.installed()).toBeFalse();
  expect(readdirSync(fixture.root).filter(name=>name.startsWith(".web-"))).toEqual([]);
});

test("missing web entry and mismatched package metadata never become active",async () => {
  for (const [contents,metadata] of [[{},webPackage],[files,{...webPackage,version:"0.46.0"}],[files,{...webPackage,name:"other"}]] as const) {
    using fixture = new LibraryFixture();
    using registry = packageRegistry(fixture.root,webPackage,contents,metadata);
    const manager = webPackageManager(process.execPath,fixture.root,registry.url);
    await expect(manager.install(new AbortController().signal)).rejects.toThrow("取得");
    expect(await manager.installed()).toBeFalse();
    expect(readdirSync(fixture.root).filter(name=>name.startsWith(".web-"))).toEqual([]);
  }
});

test("a linked web package directory cannot redirect installation or removal",async () => {
  using fixture = new LibraryFixture();
  const elsewhere = join(fixture.root,"other");
  const modules = join(elsewhere,"node_modules");
  mkdirSync(modules,{recursive:true});
  symlinkSync(elsewhere,join(fixture.root,"npm"));
  const manager = webPackageManager(process.execPath,fixture.root,()=>{ throw new Error("Unexpected download"); });
  await expect(manager.installed()).rejects.toThrow("ファイル");
  await expect(manager.install(new AbortController().signal)).rejects.toThrow("ファイル");
  await expect(manager.remove()).rejects.toThrow("ファイル");
  expect(existsSync(modules)).toBeTrue();
});
