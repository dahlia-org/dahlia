import { expect, test } from "bun:test";
import { mkdirSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { pluginSource, pluginTextLimit, type PluginPackage } from "../src/contract/chat-plugins";
import { chatPlugins } from "../src/main/chat-plugins";
import { pluginDownloader } from "../src/platform/plugin-download";
import { readPluginPackage } from "../src/platform/plugin-resources";
import { matchingCommands } from "../src/ui/chat/QuestionField";
import { LibraryFixture } from "./fixtures/library";
import { packageRegistry } from "./fixtures/package-registry";

const sample:PluginPackage = {name:"dahlia-example", version:"1.2.3", resources:[
  {kind:"prompt", name:"brief", description:"Brief", body:"Summarize this meeting."},
  {kind:"skill", name:"minutes", description:"Decisions", body:"List each decision."},
]};
const request = {id:"first", source:`npm:${sample.name}`};

test("plugin suggestions identify their source even when names overlap and never include prompt bodies", () => {
  using fixture = new LibraryFixture();
  const {plugins} = fixture.store;
  plugins.install(request.source,sample);
  plugins.install("npm:another", {...sample,name:"another"});
  const commands = plugins.commands();
  const matches = matchingCommands("/ＭＩＮＵＴＥＳ",[],false,commands);
  expect(matches.map(item => item.plugin?.plugin)).toEqual(["another",sample.name]);
  expect(matches[0].plugin?.id).not.toEqual(matches[1].plugin?.id);
  expect(matches[0].plugin).not.toHaveProperty("body");
  expect(matchingCommands("/plugin:minutes ",[],false,commands)).toEqual([]);
  expect(matchingCommands("/decisions",[],false,commands)).toEqual(matches);
});

test("recognize public sources without credentials, flags, local paths, or reserved integrations", () => {
  expect(pluginSource(" npm:@team/meeting@2.0.1 ")).toEqual({kind:"npm",name:"@team/meeting",version:"2.0.1"});
  expect(pluginSource("git:example.org/org/tools@main")).toEqual({kind:"git", url:"https://example.org/org/tools",ref:"main"});
  expect(pluginSource("https://example.org/org/tools.git#v3")).toMatchObject({ref:"v3"});
  for (const value of ["npm:pi-web-access", "npm:pi-web-access@0.47.0", "npm:pi-auto-review", "npm:pi-hermes-skills@1", "npm:../../local", "npm:foo@file:bar", "git:../repo",
    "https://user@example.org/owner/tools", "https://example.org/owner/tools?x=1", "git:example.org/owner/tools#--option", "file:/foo"]) {
    expect(() => pluginSource(value)).toThrow();
  }
});

test("only the confirmed preview is installed; changes are reversible, durable, and checked at use time", async () => {
  using fixture = new LibraryFixture();
  let downloads = 0;
  let notifications = 0;
  const {settings,chat} = chatPlugins(fixture.store.plugins, async () => { downloads++; return sample; }, () => notifications++);
  expect(await settings.inspectPlugin(request)).toEqual(sample);
  expect(await chat.pluginCommands({})).toEqual([]);
  expect(() => settings.installPlugin({id:"another"})).toThrow();
  const [plugin] = await settings.installPlugin(request);
  expect(plugin).toMatchObject({name:sample.name, skills:1, prompts:1, enabled:true});
  expect(() => settings.installPlugin(request)).toThrow();
  await expect(Promise.resolve(settings.inspectPlugin(request))).rejects.toThrow("同じ");
  expect(downloads).toBe(1);
  const [command] = await chat.pluginCommands({});
  expect(command).not.toHaveProperty("body");
  expect(await chat.pluginText(command)).toBe(sample.resources[0].body);
  await settings.changePlugin({id:plugin.id,action:"disable",expected:true});
  expect(() => settings.changePlugin({id:plugin.id,action:"remove",expected:true})).toThrow();
  expect(() => chat.pluginText(command)).toThrow();
  expect(notifications).toBe(2);
  const {plugins} = fixture.reopen();
  expect(plugins.commands()).toEqual([]);
  plugins.change(plugin.id,"enable",false);
  expect(plugins.commands().length).toBe(2);
  expect(plugins.change(plugin.id,"remove",true)).toEqual([]);
  expect(() => plugins.text(command.id)).toThrow();
  expect(fixture.reopen().plugins.list()).toEqual([]);
});

test("late completion after cancellation cannot replace a newer preview or install automatically", async () => {
  using fixture = new LibraryFixture();
  const pending = Promise.withResolvers<PluginPackage>();
  let first:AbortSignal | undefined;
  const service = chatPlugins(fixture.store.plugins, async (_,signal) => {
    if (first) return sample;
    first = signal;
    return pending.promise;
  }, () => {});
  const inspection = service.settings.inspectPlugin(request);
  expect(service.busy).toBe(true);
  await service.settings.cancelPlugin(request);
  expect(first?.aborted).toBe(true);
  await service.settings.inspectPlugin({...request,id:"second"});
  pending.resolve({...sample,version:"old"});
  await expect(Promise.resolve(inspection)).rejects.toThrow();
  expect(service.busy).toBe(false);
  expect(fixture.store.plugins.count()).toBe(0);
  expect((await service.settings.installPlugin({id:"second"}))[0].version).toBe(sample.version);
});

test("blocked instructions fail before preview, leave no registration and cannot be confirmed", async () => {
  using fixture = new LibraryFixture();
  const {settings} = chatPlugins(fixture.store.plugins, async () => ({...sample,resources:[{...sample.resources[0],body:"a\u200bb"}]}), () => {});
  await expect(Promise.resolve(settings.inspectPlugin(request))).rejects.toThrow("安全");
  expect(() => settings.installPlugin(request)).toThrow();
  expect(fixture.store.plugins.count()).toBe(0);
});

test("read only selected Markdown, not extensions, references, hidden files or symlinks", async () => {
  using fixture = new LibraryFixture();
  const root = join(fixture.root,"package");
  mkdirSync(join(root,"skills/minutes/references"),{recursive:true});
  mkdirSync(join(root,"templates"));
  writeFileSync(join(root,"package.json"),JSON.stringify({name:sample.name,version:sample.version,
    pi:{prompts:["templates", "!templates/ignored.md"],extensions:["extension.ts"]}}));
  writeFileSync(join(root,"skills/minutes/SKILL.md"),"---\r\nname: minutes\r\ndescription: Decisions\r\n---\r\nList each decision.");
  writeFileSync(join(root,"templates/brief.md"),"---\ndescription: 'Brief'\n---\nSummarize this meeting.");
  for (const file of ["extension.ts","skills/minutes/references/info.md","templates/.private.md","templates/ignored.md"]) {
    writeFileSync(join(root,file),"unlisted");
  }
  symlinkSync(join(root,"templates/brief.md"),join(root,"templates/link.md"));
  const read = () => readPluginPackage(root,new AbortController().signal);
  expect(await read()).toEqual(sample);
  writeFileSync(join(root,"templates/long.md"),"x".repeat(pluginTextLimit+1));
  await expect(read()).rejects.toThrow("上限");
});

test("bundled installer uses only the selected local registry and skips lifecycle scripts", async () => {
  using fixture = new LibraryFixture();
  const {root} = fixture;
  const {name,version} = sample;
  using registry = packageRegistry(root,{name,version},{"prompts/brief.md":"---\ndescription: Brief\n---\nSummarize this meeting."});
  const download = pluginDownloader(process.execPath,registry.url);
  expect(await download(pluginSource(request.source), new AbortController().signal)).toEqual({...sample, resources:sample.resources.slice(0,1)});
  expect(registry.paths).toEqual([`/proxy/${name}`,"/proxy/example.tgz"]);
});
