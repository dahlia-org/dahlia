import { expect, test } from "bun:test";
import { chmodSync, mkdirSync, renameSync, readFileSync, statSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { npmRegistry, piVariableLimit, piVariableName, piVariableValue, type PiLaunchChange } from "../src/contract/pi-launch";
import { GenerationSlots } from "../src/main/generation-slots";
import { piLaunch } from "../src/main/pi-launch";
import { RuntimeUnavailable } from "../src/contract/provider";
import { Harnesses } from "../src/platform/harnesses";
import { ManagedPi } from "../src/platform/pi";
import { workerFiles } from "../src/platform/pi-resources";
import { piLaunchStore } from "../src/storage/pi-launch";
import { temporaryDirectories } from "./fixtures/meetings";

const temporary = temporaryDirectories();
const variable = {action: "set", name: "MEETING_LABEL", secret: true, value: "private example"} as const;

function fixture() {
  const root = temporary();
  const store = piLaunchStore(root);
  const values = new Map<string, string>();
  const secrets = {
    get: async (id: string) => values.get(id) ?? null,
    set: async (id: string, value: string) => { values.set(id, value); },
    remove: async (id: string) => values.delete(id),
  };
  const launch = piLaunch(store, secrets);
  const change = async (change: PiLaunchChange, revision = store.read().revision) => launch.handlers.changePiLaunch({change, revision});
  return {root, file: join(root, "pi-launch.json"), store, secrets, values, launch, change};
}

test("custom registry is explicit, normalized, reversible and cannot contain credentials or configuration", async () => {
  for (const url of ["file:///tmp", "npm:pkg", "//example.org", "https://", "https://user:pass@host/", "https://@host/", "https://host?", "https://host/#abc",
    "https://host\n/", "https://host/${TOKEN}", "http://host/%0a", "https://example.org\\@other", "--config=another"]) expect(() => npmRegistry(url)).toThrow();
  const {change, launch, store} = fixture();
  expect(launch.registry()).toBe("");
  const saved = await change({action: "registry", registry: "  https://EXAMPLE.org:443/repository/npm "});
  expect(launch.registry()).toBe("https://example.org/repository/npm/");
  expect(launch.summary()).toEqual({customRegistry: true, variableCount: 0});
  await expect(change(variable, "")).rejects.toThrow("変更されました");
  expect(store.read()).toEqual(saved);
  await change({action: "registry", registry: ""});
  expect(launch.registry()).toBe("");
});

test("app-managed names, empty values, overflow and duplicate names are refused before persistence", async () => {
  for (const name of ["", "1XA", "A=B", "a-b", "A\nB", "HOME", "Path", "__proto__", "PI_CODING_AGENT_DIR", "DAHLIA_PI_AUTO_REVIEW",
    "BUN_OPTIONS", "NODE_OPTIONS", "DYLD_LIBRARY_PATH", "OPENAI_BASE_URL", "HTTPS_PROXY", "SSL_CERT_FILE"]) expect(() => piVariableName(name)).toThrow();
  for (const value of ["", "abc\0more", "会".repeat(1400)]) expect(() => piVariableValue(value)).toThrow();
  const {change, values} = fixture();
  const first = await change({...variable, name: "  MEETING_LABEL  ", secret: false});
  await expect(change(variable)).rejects.toThrow("同じ名前");
  for (let index = 1; index < piVariableLimit; index++) await change({...variable, name: `NAME_${index}`, secret: false});
  await expect(change({...variable, name: "OVERFLOW"})).rejects.toThrow("32");
  expect(values.size).toBe(0);
  await change({...variable, id: first.variables[0].id});
  expect(values.size).toBe(1);
});

test("secret values never return to the settings client or the filesystem; every launch resolves the current value", async () => {
  const {change, values, secrets, file, root, launch} = fixture();
  const saved = await change(variable);
  const {id} = saved.variables[0];
  expect(saved.variables).toEqual([{id, name: variable.name, secret: true}]);
  expect(JSON.stringify(await launch.handlers.piLaunchSettings({}))).not.toContain(variable.value);
  expect(readFileSync(file, "utf8")).not.toContain(variable.value);
  expect(statSync(file).mode & 0o777).toBe(0o600);
  expect(launch.summary()).toEqual({customRegistry: false, variableCount: 1});
  expect(await launch.environment()).toEqual({MEETING_LABEL: variable.value});
  values.set(id, "new example");
  const reopened = piLaunch(piLaunchStore(root), secrets);
  expect(await reopened.environment()).toEqual({MEETING_LABEL: "new example"});
  await change({...variable, id, secret: false, value: "new public value"});
  expect(values.size).toBe(0);
  expect(await reopened.environment()).toEqual({MEETING_LABEL: "new public value"});
  await change({action: "remove", id});
  expect(await launch.environment()).toEqual({});
});

test("denied Keychain actions do not expose errors or silently clear stored secrets", async () => {
  const {change, values, secrets, store, launch} = fixture();
  const saved = await change(variable);
  const {id} = saved.variables[0];
  const deny = async () => { throw new Error(variable.value); };
  secrets.remove = deny;
  secrets.set = deny;
  await expect(change({...variable, id, value: "next"})).rejects.toThrow("キーチェーンを更新");
  await expect(change({...variable, id, secret: false})).rejects.toThrow("キーチェーンを更新");
  await expect(change({action: "remove", id})).rejects.toThrow("キーチェーンを更新");
  expect(store.read()).toEqual(saved);
  expect(values.get(id)).toBe(variable.value);
  values.clear();
  await expect(launch.environment()).rejects.toThrow("キーチェーンから");
  secrets.get = deny;
  await expect(launch.environment()).rejects.toThrow("キーチェーンから");
  await expect(change({action: "remove", id})).rejects.toThrow("キーチェーンを更新");
  expect(store.read()).toEqual(saved);
});

test("failed metadata writes roll back newly stored, replaced and deleted secrets", async () => {
  const {change, values, store} = fixture();
  const saved = await change(variable);
  const {id} = saved.variables[0];
  store.save = () => { throw new Error("no space"); };
  for (const update of [{...variable, name: "SECOND"}, {...variable, id, value: "other"}, {action: "remove", id}] as const) {
    await expect(change(update)).rejects.toThrow("no space");
    expect([...values]).toEqual([[id, variable.value]]);
    expect(store.read()).toEqual(saved);
  }
});

test("a launch cannot race a pending change or finish with superseded values", async () => {
  const {change, launch, secrets} = fixture();
  const saved = await change(variable);
  const pending = Promise.withResolvers<string>();
  secrets.get = () => pending.promise;
  const reading = launch.environment();
  const editing = change({action: "remove", id: saved.variables[0].id});
  await expect(change(variable)).rejects.toThrow("変更されました");
  await expect(launch.environment()).rejects.toThrow("変更されました");
  pending.resolve(variable.value);
  await expect(reading).rejects.toThrow("変更されました");
  await editing;
  expect(await launch.environment()).toEqual({});
});

test("unsafe or malformed launch files fail closed without exposing their contents", async () => {
  const {change, launch, file} = fixture();
  const saved = await change(variable);
  chmodSync(file, 0o644);
  expect(launch.summary()).toBeUndefined();
  await expect(launch.environment()).rejects.toThrow("実行設定");
  chmodSync(file, 0o600);
  writeFileSync(file, JSON.stringify({...saved, variables: [{...saved.variables[0], name: "BUN_OPTIONS"}]}));
  await expect(launch.environment()).rejects.toThrow("実行設定");
  const other = temporary();
  symlinkSync(file, join(other, "pi-launch.json"));
  expect(() => piLaunchStore(other).read()).toThrow("実行設定");
});

test("managed Bun installs a locked local fixture from the chosen registry and only worker processes receive variables", async () => {
  const {root, launch, change, values} = fixture();
  const name = "@earendil-works/pi-coding-agent";
  const keys=new Map([["fixture","saved"]]);
  let locked=false, enablePi=true;
  const provider = new ManagedPi(process.execPath, root, root, new GenerationSlots(), launch,{
    accounts:async()=>{if (locked) throw Error();return [...keys.keys()];},get:async()=>{throw new Error("Catalog must not read key values");},
    set:async(name,value)=>{keys.set(name,value);},remove:async name=>keys.delete(name),
  },undefined,undefined,new Harnesses(()=>({enablePi,enableClaude:false,enableCodex:false})));
  await change({action:"managed",managed:true});
  expect(await provider.models()).toEqual([]);
  await expect(provider.models(false,"fixture")).rejects.toThrow("インストール");
  const version = provider.version;
  mkdirSync(join(root, "package"));
  writeFileSync(join(root, "package/package.json"), JSON.stringify({name, version}));
  const archive = Bun.spawnSync(["/usr/bin/tar", "-czf", "-", "-C", root, "package"]);
  expect(archive.exitCode).toBe(0);
  const integrity = "sha512-" + Bun.CryptoHasher.hash("sha512", archive.stdout, "base64");
  const manifest = {name: "dahlia-managed-pi", dependencies: {[name]: version}};
  writeFileSync(join(root, "package.json"), JSON.stringify(manifest));
  writeFileSync(join(root, "bun.lock"), JSON.stringify({lockfileVersion: 1, configVersion: 1, workspaces: {"": manifest},
    packages: {[name]: [`${name}@${version}`, "", {}, integrity]}}));
  for (const file of workerFiles) writeFileSync(join(root, file), "");
  writeFileSync(join(root, "worker.mjs"), `
    const {MEETING_LABEL, HOME, PI_CODING_AGENT_DIR, PI_TELEMETRY} = process.env;
    if (HOME !== PI_CODING_AGENT_DIR || PI_TELEMETRY !== "0") process.exit(1);
    console.log(JSON.stringify({models:[{provider:"fixture",model:MEETING_LABEL}],accounts:[],keyProviders:["fixture"]}));
  `);
  const requests: string[] = [];
  const server = Bun.serve({hostname: "127.0.0.1", port: 0, fetch(request) {
    requests.push(request.url);
    return new Response(new Uint8Array(archive.stdout));
  }});
  try {
    await change({action: "registry", registry: `${server.url}proxy/`});
    const {variables} = await change(variable);
    await provider.install();
    expect(await provider.models()).toEqual([{provider: "fixture", model: variable.value}]);
    enablePi=false;
    expect(await provider.installed()).toBe(true);
    expect(await provider.models()).toEqual([]);
    expect(await provider.models(false,undefined,true)).toEqual([]);
    await expect(provider.models(false,"fixture")).rejects.toThrow("有効");
    await expect(provider.complete({provider:"fixture",model:"test",prompt:"test",system:""},AbortSignal.timeout(1000))).rejects.toThrow("有効");
    enablePi=true;
    expect(await provider.models()).toEqual([{provider:"fixture",model:variable.value}]);
    expect(requests.length).toBeGreaterThan(0);
    expect(requests.every(url => url.startsWith(`${server.url}proxy/`) && !url.includes(variable.value))).toBe(true);
    values.set(variables[0].id, "changed");
    expect(await provider.models(true)).toEqual([{provider: "fixture", model: "changed"}]);
    const worker=join(root,"worker.mjs");
    const previous=readFileSync(worker,"utf8");
    const confirmed=["openai-codex","fixture.cloud.databricks.com"];
    const connected=confirmed.map(provider=>({provider,model:"available"}));
    writeFileSync(worker,`console.log(JSON.stringify(${JSON.stringify({models:connected,accounts:confirmed,keyProviders:["fixture"]})}));`);
    locked=true;
    expect(await provider.models(true)).toEqual(connected);
    for (const id of confirmed) expect(await provider.models(false,id)).toEqual(connected);
    await expect(provider.models(false,"fixture")).rejects.toThrow("キーチェーン");
    writeFileSync(worker,previous);
    locked=false;
    expect(await provider.models(false,"fixture")).toEqual([{provider:"fixture",model:"changed"}]);
    expect(await provider.modelKeyProviders()).toEqual([{provider:"fixture",saved:true}]);
    await expect(provider.credential("unknown","test")).rejects.toThrow("接続先");
    await expect(provider.credential("fixture"," !command")).rejects.toThrow("API キー");
    expect(provider.accountRevision).toBe(0);
    await provider.credential("fixture",null);
    expect(await provider.models()).toEqual([]);
    expect(await provider.modelKeyProviders()).toEqual([{provider:"fixture",saved:false}]);
    await provider.credential("fixture"," updated ");
    expect(keys.get("fixture")).toBe("updated");
    expect(await provider.models()).toEqual([{provider:"fixture",model:"changed"}]);
    expect(provider.accountRevision).toBe(4);
    await expect(change({action:"binary",binary:process.execPath})).rejects.toThrow("Pi SDK");
    const request={provider:"openai-codex",model:"example",prompt:"test",system:"",onDispatch:()=>{dispatched=true;}};
    let dispatched=false;
    const held=Promise.withResolvers<void>();
    const changing=provider.changeCredential(()=>held.promise);
    expect(provider.accountRevision).toBe(5);
    await expect(provider.complete(request,new AbortController().signal)).rejects.toThrow("接続が変更");
    expect(dispatched).toBe(false);
    held.reject(new Error("cancelled"));
    await expect(changing).rejects.toThrow("cancelled");
    expect(provider.accountRevision).toBe(6);
    values.delete(variables[0].id);
    await expect(provider.models(true,"fixture")).rejects.toBeInstanceOf(RuntimeUnavailable);
    await expect(provider.complete(request,new AbortController().signal)).rejects.toBeInstanceOf(RuntimeUnavailable);
    expect(dispatched).toBe(false);
    values.set(variables[0].id,"changed");
    expect(await provider.models(false,"fixture")).toEqual([{provider:"fixture",model:"changed"}]);
    await change({action: "registry", registry: ""});
    expect(await provider.installed()).toBe(true);
    await expect(provider.uninstall(launch.read().revision)).rejects.toThrow("オフ");
    const external=join(root,"external/node_modules/@earendil-works");
    const sdk=join(external,"pi-coding-agent");
    for (const dir of [sdk,join(external,"pi-ai"),join(external,"pi-mcp")]) mkdirSync(dir,{recursive:true});
    writeFileSync(join(sdk,"package.json"),JSON.stringify({name,version:"1.10.1",main:"index.js",bin:{pi:"cli.js"}}));
    writeFileSync(join(sdk,"index.js"),'export const source="external";');
    writeFileSync(join(sdk,"cli.js"),"#!/usr/bin/env node\n",{mode:0o755});
    const binary=join(root,"pi");
    symlinkSync(join(sdk,"cli.js"),binary);
    writeFileSync(worker,'import {source} from "@earendil-works/pi-coding-agent";console.log(JSON.stringify({models:[{provider:"fixture",model:source}],accounts:[],keyProviders:["fixture"]}));');
    await change({action:"binary",binary});
    const off=await change({action:"managed",managed:false});
    provider.launchChanged("Pi");
    expect(await provider.activeVersion()).toBe("1.10.1");
    expect(await provider.models()).toEqual([{provider:"fixture",model:"external"}]);
    renameSync(binary,binary+".moved");
    expect(await provider.installed()).toBe(false);
    expect(await provider.models()).toEqual([]);
    await expect(provider.complete(request,new AbortController().signal)).rejects.toBeInstanceOf(RuntimeUnavailable);
    renameSync(binary+".moved",binary);
    await expect(provider.uninstall("stale")).rejects.toThrow();
    await provider.uninstall(off.revision);
    expect(await provider.managedInstalled()).toBe(false);
    expect(await provider.models(true)).toEqual([{provider:"fixture",model:"external"}]);
    expect(launch.read().binary).toBe(binary);
    expect(launch.read().variables).toEqual(variables);
    expect(keys.get("fixture")).toBe("updated");
    const previousPath=process.env.PATH;
    try {
      process.env.PATH=root;
      await change({action:"binary",binary:""});
      expect(await provider.activeVersion()).toBe("1.10.1");
    } finally { process.env.PATH=previousPath; }
  } finally { server.stop(true); }
});

test("launch paths and credentials stay local to the chosen harness", async()=>{
  const {root,secrets,launch}=fixture();
  const codex=piLaunch(piLaunchStore(root,"Codex"),secrets);
  const claude=piLaunch(piLaunchStore(root,"Claude"),secrets);
  const set=async (runtime:typeof launch,change:PiLaunchChange)=>runtime.handlers.changePiLaunch({revision:runtime.read().revision,change});
  await expect(set(codex,{action:"binary",binary:"relative/path"})).rejects.toThrow();
  await expect(set(codex,{action:"binary",binary:join(root,"missing")})).rejects.toThrow();
  await set(codex,{action:"binary",binary:process.execPath});
  const key={...variable,name:"OPENAI_API_KEY"};
  const saved=await set(codex,key);
  expect(JSON.stringify(saved)).not.toContain(variable.value);
  expect(piLaunchStore(root,"Codex").read().binary).toBe(process.execPath);
  expect(await codex.environment()).toEqual({OPENAI_API_KEY:variable.value});
  await expect(set(launch,key)).rejects.toThrow();
  await expect(set(claude,key)).rejects.toThrow();
  await expect(set(claude,{...key,name:"NODE_OPTIONS"})).rejects.toThrow();
  await set(claude,{...key,name:"ANTHROPIC_API_KEY"});
  expect(await claude.environment()).toEqual({ANTHROPIC_API_KEY:variable.value});
  expect(claude.read().binary).toBeUndefined();
  expect(await launch.environment()).toEqual({});
  await set(codex,{action:"binary",binary:""});
  expect(codex.read().binary).toBe("");
});


test("legacy Pi Bun paths are never treated as Pi executables",async()=>{
  const {file,store,change}=fixture();
  const previous=await change({action:"registry",registry:"https://example.org/"});
  writeFileSync(file,JSON.stringify({...previous,binary:process.execPath}));
  expect(store.read()).toEqual(previous);
});
