import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { existsSync, linkSync, mkdirSync, readdirSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { allowsMeetingTool } from "../src/contract/agent-tools";
import { defaultAvatar } from "../src/contract/agent-avatar";
import { databaseName, Store } from "../src/storage/store";
import { agentPackages } from "../src/main/agent-packages";
import { collectPackageFiles, readAgentPackage } from "../src/platform/agent-archive";
import { parsePackage } from "../src/storage/agent-package/contents";
import { decodeDefinition, encodeDefinition, type Definition } from "../src/storage/agent-package/definition";
import { packageSchedules, portableSchedules } from "../src/storage/agent-package/schedule";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const encoder = new TextEncoder();
const policy = {allowed:["mcp__dahlia__query_*"], denied:["*projects"], workers:{denied:["query_meetings"]}};
const config: Definition = {
  schemaVersion:2, id:"minutes", version:"1.0.0", identity:{name:"Minutes", summary:{en:"Review", ja:"記録"}, avatar:"mascot:M1", color:"#b8d9e8"},
  skills:["agenda"], tools:policy, connectors:[{id:"feed", kind:"mcp", name:"Feed", required:true, purpose:{en:"Updates"}}],
  views:[{path:"views/index.html", name:{en:"List", ja:"一覧"}}, {path:"work/summary.md", name:{en:"Summary", ja:"要約"}}],
  automation:{sources:[{id:"updates", name:"Updates", kind:"mcp", connector:"feed", instructions:"Review", intervalMinutes:15, service:"", options:{}}],
    schedules:[{id:"weekly", name:{en:"Agenda"}, prompt:{en:"Review", ja:"確認"}, schedule:"every friday at 6:15 pm"}]},
};

test("meeting subscriptions round-trip without changing a signal into a transcript task",()=>{
  const schedules=(["started","finished","meetingStarted","meetingEnded","meetingAfterTranscript"] as const).map(trigger=>({trigger,minutes:0,prompt:"Review"}));
  const automation=portableSchedules(schedules,[]);
  const encoded=encodeDefinition({...config,automation});
  expect(packageSchedules(decodeDefinition(encoded),"en").schedules).toEqual(schedules);
  const source={...automation.sources[0]!,options:{meetingStarted:true,meetingEnded:true,waitForTranscript:false}};
  const imported={...config,automation:{schedules:[],sources:[source]}};
  expect(packageSchedules(imported,"en").schedules).toEqual(schedules.slice(2,4));
  source.options.waitForTranscript=true;
  expect(packageSchedules(imported,"en").schedules).toEqual([schedules[2],schedules[4]]);
  Object.assign(source.options,{electrobunRunTask:true});
  expect(()=>decodeDefinition(encoder.encode(JSON.stringify(imported)))).toThrow();
});

function entries() {
  const files = new Map<string, Uint8Array>();
  files.set("bot.json", encodeDefinition(config));
  files.set("SOUL.md", encoder.encode("会議を記録"));
  files.set("skills/agenda/SKILL.md", encoder.encode("---\nname: agenda\ndescription: Action items\n---\nCheck due dates."));
  files.set("views/index.html", encoder.encode("<script>throw new Error()</script>"));
  files.set("views/logo.png", new Uint8Array([255,0,0]));
  return files;
}

function setup(fixture: LibraryFixture) {
  const source = join(fixture.root, "package");
  mkdirSync(join(source,"skills/agenda"), {recursive:true});
  mkdirSync(join(source,"views"));
  for (const [path, data] of entries()) writeFileSync(join(source, path), data);
  const changes:string[] = [];
  const controller = agentPackages({root:fixture.root, assistant:fixture.store.assistant, helper:"unused", idle:()=>{},
    chooseSource:async () => source, readUrl:async () => { throw new Error("unused"); }, chooseDirectory:async () => undefined, changed:id => changes.push(id), show:()=>{}});
  return {source, api:controller.requests, changes};
}

test("review pins bytes, scopes skills and schedules, and rejects reused or mismatched decisions", async () => {
  using fixture = new LibraryFixture();
  const {source, api, changes} = setup(fixture);
  const review = (await api.reviewAgentPackage({language:"ja"}))!;
  expect(review).toMatchObject({summary:"記録", avatar:"mascot:M1",color:"#b8d9e8", skills:["agenda"], inactive:["Updates"], connectors:["Feed"], tools:policy,
    schedules:[{name:"Agenda",trigger:"friday", minutes:1095, prompt:"確認"}]});
  const {token} = review;
  writeFileSync(join(source,"SOUL.md"), "changed");
  expect(await api.previewAgentFile({token, path:"SOUL.md", offset:0})).toEqual({text:"会議を記録"});
  expect(await api.previewAgentFile({token, path:"views/logo.png", offset:0})).toBeNull();
  expect(() => api.previewAgentFile({token, path:"../other", offset:0})).toThrow();
  await expect(api.exportAgentPackage({token})).rejects.toThrow();
  for (const selected of [[-1],[0,0],[1],[0.1]]) {
    await expect(api.importAgentPackage({token,name:"test",selected})).rejects.toThrow();
  }
  expect(fixture.store.assistant.agents()).toEqual([]);
  expect(readdirSync(join(fixture.root,"agents"))).toEqual([]);
  const input = {token, name:"議事録", selected:[0]};
  const id = await api.importAgentPackage(input);
  expect(changes).toEqual([id]);
  await expect(api.importAgentPackage(input)).rejects.toThrow();
  const {assistant, tasks} = fixture.reopen();
  const agent = assistant.agent(id);
  expect(agent).toMatchObject({avatar:"mascot:M1",color:"#b8d9e8",language:"auto"});
  expect(agent).toMatchObject({name:"議事録", paused:true, dreaming:false, skills:[], soul:"会議を記録", bundle:{tools:policy, skills:["agenda"]}});
  expect(assistant.skills.list()).toEqual([]);
  expect(tasks.inbox(id).schedules).toMatchObject(review.schedules);
  expect(assistant.home(id).inspect().views).toEqual(config.views);
  expect(assistant.home(id).file("views/index.html")?.body).toContain("<script>");
  expect(existsSync(join(assistant.home(id).path, "work/summary.md"))).toBe(false);
  assistant.saveAgent({...agent, bundle:undefined, name:"Updated"});
  expect(assistant.agent(id).bundle?.tools).toEqual(policy);
  const chat = assistantRequests(fixture.store, async ({system, tools}) => {
    expect(system).toContain("Check due dates.");
    expect(tools?.definitions.map(item => item.name)).toEqual(["query_meetings"]);
    expect(() => tools!.execute("query_projects", {})).toThrow();
    return "OK";
  });
  const target = {id,scope:"agent",prompt:"質問"} as const;
  await expect(chat.sendChat({...target,external:{host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"}})).rejects.toThrow("外部");
  expect(assistant.conversations(target).threads).toHaveLength(0);
  await chat.generate({...target,operation:"chat",searchMeetings:true});
  await chat.sendChat({...target,searchMeetings:true});
  await Bun.sleep(0);
  assistant.removeAgent({id, revision:2, trashHome:false});
  expect(assistant.agents()).toEqual([]);
});

test("export includes reviewed assets and explicitly attached skills, not work, history, memory or unregistered files", async () => {
  using fixture = new LibraryFixture();
  const {api} = setup(fixture);
  const {assistant} = fixture.store;
  const first = (await api.reviewAgentPackage({language:"en"}))!;
  const agent = await api.importAgentPackage({token:first.token, name:"Minutes", selected:[]});
  const original = assistant.agent(agent);
  assistant.saveAgent({...original, avatar:"mascot:R3",color:"#c5dfb5", skills:["action-items"], soul:"new role", memory:original.memory + "private memory"});
  const home = assistant.home(agent);
  for (const path of ["work/summary.md", "views/secret.md", "skills/agenda/secret.md"]) writeFileSync(join(home.path,path), "not portable");
  assistant.append({id:agent,scope:"agent"},undefined,"user","private conversation");
  const review = (await api.reviewAgentPackage({agent, language:"ja"}))!;
  expect(review).toMatchObject({avatar:"mascot:R3",color:"#c5dfb5"});
  expect(review.schedules).toEqual([]);
  expect(review.inactive).toEqual(["Updates"]);
  expect(review.files.map(file=>file.path).sort()).toEqual([...entries().keys(), "skills/action-items/SKILL.md"].sort());
  const {token} = review;
  expect((await api.previewAgentFile({token,path:"SOUL.md",offset:0}))?.text).toBe("new role");
  await expect(api.importAgentPackage({token, name:"other", selected:[]})).rejects.toThrow();
  expect(await api.exportAgentPackage({token})).toBe(false);
  await api.discardAgentPackage({token});
  expect(() => api.previewAgentFile({token,path:"SOUL.md",offset:0})).toThrow();
  writeFileSync(join(home.path,"SOUL.md"), "external edit");
  await expect(api.reviewAgentPackage({agent, language:"ja"})).rejects.toThrow("変更");
});

test("v55 restores package appearance, preserves old clients and rejects malformed or stale edits atomically", async () => {
  using fixture = new LibraryFixture();
  const {api} = setup(fixture);
  const {token} = (await api.reviewAgentPackage({language:"en"}))!;
  const id = await api.importAgentPackage({token,name:"Minutes",selected:[]});
  fixture.store.close();
  const db = new Database(join(fixture.root,databaseName));
  db.exec("ALTER TABLE agents DROP COLUMN avatar; ALTER TABLE agents DROP COLUMN color; PRAGMA user_version=55");
  db.close();
  fixture.store = new Store(fixture.root);
  const {assistant} = fixture.store;
  const previous = assistant.agent(id);
  expect(previous).toMatchObject({avatar:"mascot:M1",color:"#b8d9e8"});
  expect(assistant.agentRoster()).toEqual([{id,name:"Minutes",avatar:"mascot:M1",color:"#b8d9e8"}]);
  for (const invalid of [{avatar:"../other"},{color:"url(example)"},{color:undefined},{avatar:undefined}]) {
    expect(()=>assistant.saveAgent({...previous,...invalid,name:"Should roll back"} as typeof previous)).toThrow("アイコン");
  }
  expect(()=>assistant.saveAgent({...previous,name:"あ".repeat(81)})).toThrow("80");
  expect(assistant.agent(id)).toEqual(previous);
  assistant.saveAgent({...previous,avatar:"mascot:H2",color:"#ffffff"});
  expect(()=>assistant.saveAgent(previous)).toThrow("開き直し");
  assistant.saveAgent({...assistant.agent(id),avatar:undefined,color:undefined,name:"Renamed"});
  expect(fixture.reopen().assistant.agent(id)).toMatchObject({avatar:"mascot:H2",color:"#ffffff",name:"Renamed"});
  expect(fixture.store.assistant.agentRoster()).toEqual([{id,name:"Renamed",avatar:"mascot:H2",color:"#ffffff"}]);
});

test("unknown package images and colors never reach the renderer as paths or styles", async () => {
  using fixture = new LibraryFixture();
  const {source,api} = setup(fixture);
  const identity = {...config.identity, avatar:"https://example.invalid/image",color:"var(--red)"};
  writeFileSync(join(source,"bot.json"),encodeDefinition({...config,identity}));
  const review = (await api.reviewAgentPackage({language:"en"}))!;
  expect(review).toMatchObject(defaultAvatar(config.id));
  const id = await api.importAgentPackage({token:review.token,name:"Other",selected:[]});
  expect(fixture.reopen().assistant.agent(id)).toMatchObject(defaultAvatar(config.id));
});

test("preview uses bounded UTF-8 pages and drops a superseded selection", async () => {
  using fixture = new LibraryFixture();
  const {api,source} = setup(fixture);
  const text = "録音🎵".repeat(4000);
  writeFileSync(join(source,"SOUL.md"),text);
  const first = (await api.reviewAgentPackage({language:"en"}))!;
  const second = (await api.reviewAgentPackage({language:"ja"}))!;
  const params = {token:second.token, path:"SOUL.md", offset:0};
  expect(() => api.previewAgentFile({...params,token:first.token})).toThrow();
  let result = "";
  for (;;) {
    const page = (await api.previewAgentFile(params))!;
    expect(Buffer.byteLength(page.text)).toBeLessThanOrEqual(16384);
    result += page.text;
    if (!page.next) break;
    params.offset = page.next;
  }
  expect(result).toBe(text);
});

test("invalid manifests, path aliases, private paths and filesystem links are rejected", async () => {
  using fixture = new LibraryFixture();
  const {source} = setup(fixture);
  const wrapped = new Map([...entries()].map(([path,data]) => [`agent/${path}`, data]));
  expect(parsePackage(wrapped).definition.id).toBe("minutes");
  for (const path of ["views/../work/private", "views/INDEX.html", "views/node_modules/node", "skills/other/notes", "MEMORY.md", "work/report.md"]) {
    expect(() => parsePackage(entries().set(path, encoder.encode("no")))).toThrow();
  }
  for (const change of [{id:".."}, {schemaVersion:1}, {tools:{}}, {tools:{...policy, allowed:false}}, {skills:["missing"]}]) {
    expect(() => parsePackage(entries().set("bot.json", encoder.encode(JSON.stringify({...config,...change}))))).toThrow();
  }
  symlinkSync(join(source,"skills"), join(source,"views/other"));
  await expect(collectPackageFiles(source,["views/other/agenda/SKILL.md"], true)).rejects.toThrow();
  await expect(readAgentPackage("unused",source)).rejects.toThrow();
  linkSync(join(source,"SOUL.md"), join(source,"views/private"));
  await expect(collectPackageFiles(source,["views/private"], true)).rejects.toThrow();
});

test("omitted and null allowlists keep profile tools but empty allowlists disable them", () => {
  for (const allowed of [undefined,null,[]]) {
    const manifest=encoder.encode(JSON.stringify({...config,tools:{...policy,allowed}}));
    const tools=parsePackage(entries().set("bot.json",manifest)).definition.tools;
    expect(allowsMeetingTool(tools,"query_meetings")).toBe(allowed==null);
    expect(allowsMeetingTool(tools,"query_projects")).toBe(false);
  }
});

test("tool names use whole matches, both spellings, worker restrictions and deny precedence", () => {
  expect(allowsMeetingTool(policy,"query_meetings")).toBe(true);
  expect(allowsMeetingTool(policy,"query_meetings", true)).toBe(false);
  expect(allowsMeetingTool(policy,"query_projects")).toBe(false);
  expect(allowsMeetingTool({...policy, allowed:[]},"query_meetings")).toBe(false);
  expect(allowsMeetingTool({...policy, allowed:["meetings"]},"query_meetings")).toBe(false);
  expect(allowsMeetingTool({...policy, denied:["mcp__dahlia__*ing*"]},"query_meetings")).toBe(false);
  expect(allowsMeetingTool({...policy, allowed:["query.*"]},"query_meetings")).toBe(false);
});

test("portable timers preserve explicit weekday and weekly review distinctions", () => {
  const items = (["monday", "weeklyReview", "weeklyReview", "weekday", "daily", "interval", "sunday", "rollingReview"] as const)
    .map(trigger => ({trigger,minutes:90,prompt:"Review"}));
  const automation = portableSchedules(items, []);
  expect(packageSchedules({...config,automation},"ja").schedules).toEqual(items);
});

test("calendar sources stay opt-in, preserve compound timing and never infer summary access from 24 hours", async () => {
  using fixture = new LibraryFixture();
  const {source,api}=setup(fixture);
  const sourceBase={kind:"calendar" as const,intervalMinutes:15,service:"",instructions:"Review",leadHours:24};
  const automation={schedules:[],sources:[
    {...sourceBase,id:"compound",name:"Plan",dailyAt:"07:15",leadHours:0.5,options:{weeklyAt:"15:30",weekday:6,acceptedOnly:true}},
    {...sourceBase,id:"before",name:"Titles",options:{}},
    {...sourceBase,id:"series",name:"Summaries",options:{includeSeriesSummaries:true}},
    {...sourceBase,id:"skip",name:"Not selected",dailyAt:"10:00",options:{}},
  ]};
  writeFileSync(join(source,"bot.json"),encodeDefinition({...config,automation}));
  const review=(await api.reviewAgentPackage({language:"en"}))!;
  expect(review.inactive).toEqual([]);
  expect(review.schedules).toMatchObject([
    {name:"Plan",trigger:"calendar",calendar:{dailyAt:"07:15",weeklyAt:"15:30",weekday:6,acceptedOnly:true,leadHours:0.5}},
    {name:"Titles",trigger:"calendar",calendar:{leadHours:24,acceptedOnly:false}},
    {name:"Summaries",trigger:"preparation"},
    {name:"Not selected",trigger:"calendar"},
  ]);
  const agent=await api.importAgentPackage({token:review.token,name:"Minutes",selected:[0,1,2]});
  expect(fixture.store.assistant.agent(agent).paused).toBe(true);
  expect(fixture.store.tasks.calendarSignals.needsSnapshot()).toBe(false);
  const exported=(await api.reviewAgentPackage({agent,language:"en"}))!;
  expect(exported.inactive).toEqual([]);
  expect(exported.schedules).toHaveLength(3);
  expect(exported.schedules).toEqual(expect.arrayContaining(review.schedules.slice(0,3)));
});

test("packages reject ambiguous or invalid calendar grants before review",()=>{
  const base={kind:"calendar" as const,id:"test",name:"Plan",intervalMinutes:15,service:"",instructions:"Review",options:{}};
  for (const input of [{},{leadHours:168},{dailyAt:"24:00"},{leadHours:1,options:{weekday:2}},
    {options:{weeklyAt:"08:00",weekday:8}},{leadHours:24,options:{acceptedOnly:"false"}},
    {leadHours:24,dailyAt:"07:00",options:{includeSeriesSummaries:true}},
    {leadHours:24,options:{acceptedOnly:true,includeSeriesSummaries:true}}]) {
    const automation={schedules:[],sources:[{...base,...input}]};
    expect(()=>parsePackage(entries().set("bot.json",encodeDefinition({...config,automation})))).toThrow();
  }
});
