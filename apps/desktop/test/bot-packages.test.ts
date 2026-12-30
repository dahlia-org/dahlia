import { expect, test } from "bun:test";
import { existsSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { emptyMemory } from "../src/contract/assistant";
import { agentPackages } from "../src/main/agent-packages";
import { decodePackage, readAgentPackage, writeAgentPackage } from "../src/platform/agent-archive";
import { installPackageHome } from "../src/platform/agent-install";
import { downloadBot } from "../src/platform/bot-download";
import { parsePackage } from "../src/storage/agent-package/contents";
import { encodeDefinition } from "../src/storage/agent-package/definition";
import { orcaTimer } from "../src/storage/agent-package/orca-bot";
import { packageSchedules, portableSchedules } from "../src/storage/agent-package/schedule";
import { LibraryFixture } from "./fixtures/library";

const encoder = new TextEncoder();
const orca = {
  schemaVersion:1, name:"stank", avatar:{mascot:"H1", color:"#C5DFB5", outfit:"hat"}, purpose:"Shower reminder.", agentHint:"codex",
  skills:[{name:"stank-garden"}], connectors:[{kind:"slack"}],
  tools:[{id:"search", name:"search", url:"https://mcp.example.com/mcp", headerNames:["Authorization"]}],
  schedules:[
    {id:"s1", name:"Shower reminder", prompt:"Remind the user to shower.", rrule:"0 20 * * *", timezone:"UTC", results:"chat"},
    {id:"s2", name:"Monthly", prompt:"Check.", rrule:"0 9 1 * *", results:"chat"},
    {id:"s3", name:"Slack digest", prompt:"Post a digest.", rrule:"FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;BYHOUR=9;BYMINUTE=30", results:"slack-channel"},
  ],
  eventSuggestions:[{id:"e1", name:"New issue", prompt:"Triage.", source:"github", event:"issues.opened", results:"chat"}],
  memory:[{topic:"habits"}], setupNote:"Ask for the time zone.", future:true,
};

function orcaFiles(prefix = "", bot: object = orca) {
  return new Map<string, Uint8Array>([
    [`${prefix}dev.orca.bot-sharing/bot.json`, encoder.encode(JSON.stringify(bot))],
    [`${prefix}dev.orca.bot-sharing/manifest.json`, encoder.encode("{}")],
    [`${prefix}SOUL.md`, encoder.encode("Remind, never lecture.")],
    [`${prefix}skills/stank-garden/SKILL.md`, encoder.encode("---\nname: stank-garden\ndescription: Keep it short\n---\nOne line.")],
    [`${prefix}skills/stank-garden/scripts/run.sh`, encoder.encode("echo hi")],
    [`${prefix}memory/habits.md`, encoder.encode("Showers at night.")],
    [`${prefix}avatar.png`, new Uint8Array([137,80,78,71])],
  ]);
}

test("an Orca Bots package becomes a Dahlia definition and lists every part it leaves out", () => {
  for (const prefix of ["", "stank/"]) {
    const {definition, files, soul, unsupported, note} = parsePackage(orcaFiles(prefix));
    expect(definition).toMatchObject({schemaVersion:2, id:"orca-stank", identity:{name:"stank", summary:{en:"Shower reminder."}, avatar:"mascot:H1", color:"#c5dfb5"},
      skills:["stank-garden"], tools:{denied:[], workers:{denied:[]}}, views:[], automation:{sources:[]},
      connectors:[{id:"slack", name:"Slack", kind:"mcp", required:true, purpose:{en:"Slack"}}]});
    expect(definition.tools.allowed).toBeUndefined();
    expect(definition.automation.schedules).toEqual([
      {id:"schedule-0", name:{en:"Shower reminder"}, schedule:"daily at 20:00", prompt:{en:"Remind the user to shower."}},
      {id:"schedule-1", name:{en:"Monthly"}, schedule:"0 9 1 * *", prompt:{en:"Check."}},
      {id:"schedule-2", name:{en:"Slack digest"}, schedule:"weekdays at 9:30", prompt:{en:"Post a digest."}},
    ]);
    expect(soul).toBe("Remind, never lecture.");
    expect([...files.keys()].sort()).toEqual(["SOUL.md", "bot.json", "skills/stank-garden/SKILL.md", "skills/stank-garden/scripts/run.sh"]);
    expect(note).toBe("Ask for the time zone.");
    expect(unsupported).toEqual([
      {part:"field", name:"future"}, {part:"tool", name:"search (https://mcp.example.com/mcp)"}, {part:"event", name:"New issue"},
      {part:"memory", name:"habits"}, {part:"timezone", name:"Shower reminder (UTC)"},
      {part:"results", name:"Slack digest (slack-channel)"}, {part:"avatar", name:"outfit"}, {part:"avatar", name:"avatar.png"},
    ]);
  }
});

test("bot.json chooses its format by schema, and standalone JSON gets an empty role", () => {
  const dahlia = {schemaVersion:2, id:"minutes", version:"1.0.0", identity:{name:"Minutes", summary:{en:"Review"}, avatar:"mascot:M1", color:"#b8d9e8"},
    connectors:[], tools:{denied:[], workers:{denied:[]}}, skills:[], automation:{sources:[], schedules:[]}, views:[]};
  const soul = encoder.encode("Role");
  expect(parsePackage(new Map([["bot.json", encodeDefinition(dahlia as never)], ["SOUL.md", soul]])).definition.id).toBe("minutes");
  expect(() => parsePackage(new Map([["agent.json", encodeDefinition(dahlia as never)], ["SOUL.md", soul]]))).toThrow();
  expect(() => parsePackage(orcaFiles().set("bot.json", encodeDefinition(dahlia as never)))).toThrow();
  const root = parsePackage(new Map([["bot.json", encoder.encode(JSON.stringify({schemaVersion:1, name:"떡이", purpose:""}))], ["SOUL.md", soul]]));
  expect(root.definition).toMatchObject({id:expect.stringMatching(/^orca-[a-f0-9]{12}$/), identity:{name:"떡이", summary:{en:"떡이"}}});
  const standalone = parsePackage({json:encoder.encode(JSON.stringify({schemaVersion:1, name:"bond"}))});
  expect(standalone.soul).toBe("");
  expect(standalone.unsupported).toEqual([{part:"missing", name:"SOUL.md"}]);
  const setupNote = "First step\nSecond step";
  const json = encoder.encode(JSON.stringify({...orca, setupNote}));
  const single = parsePackage({json});
  expect(() => parsePackage(new Map([["bot.json", json]]))).toThrow();
  expect(() => parsePackage(new Map([["dev.orca.bot-sharing/bot.json", json], ["dev.orca.bot-sharing/manifest.json", soul]]))).toThrow();
  expect(() => parsePackage(new Map([["bot.json", encodeDefinition(dahlia as never)]]))).toThrow();
  const native = parsePackage({json:encoder.encode(JSON.stringify({...dahlia, skills:["notes"],
    views:[{name:{en:"List"}, path:"views/list.html"}, {name:{en:"Draft"}, path:"work/draft.md"}]}))});
  expect(native.definition.skills).toEqual([]);
  expect(native.definition.views.map(view => view.path)).toEqual(["work/draft.md"]);
  expect(native.unsupported.map(part => part.name)).toEqual(["SOUL.md", "skills/notes/SKILL.md", "views/list.html"]);
  expect(single.note).toBe(setupNote);
  expect(single.definition.skills).toEqual([]);
  expect(single.unsupported).toContainEqual({part:"missing", name:"skills/stank-garden/SKILL.md"});
  const incomplete = orcaFiles();
  incomplete.delete("skills/stank-garden/SKILL.md");
  expect(() => parsePackage(incomplete)).toThrow();
  expect(() => parsePackage(orcaFiles("", {...orca, schemaVersion:2}))).toThrow("新しい形式");
  for (const change of [{name:""}, {connectors:[{kind:"jira"}]}, {skills:[{name:"Bad Name"}]}, {schedules:"daily"}]) {
    expect(() => parsePackage(orcaFiles("", {...orca, ...change}))).toThrow();
  }
  const extra = orcaFiles();
  extra.set("../escape.md", soul);
  expect(() => parsePackage(extra)).toThrow();
  expect(() => parsePackage(new Map([["bot.json", encodeDefinition(dahlia as never)], ["agent.json", encodeDefinition(dahlia as never)], ["SOUL.md", soul]]))).toThrow();
});

test("skill attachments have the same size limit before and after conversion", () => {
  const path = "skills/stank-garden/assets/data";
  const files = orcaFiles().set(path, new Uint8Array(1_048_576));
  const native = parsePackage(files).files;
  for (const input of [files, native]) {
    expect(parsePackage(input).assets).toContain(path);
    expect(() => parsePackage(input.set(path, new Uint8Array(1_048_577)))).toThrow();
  }
});

test("Orca Slack and Gmail events become paused prompt-based intake that the user assigns", async () => {
  const event = {prompt:"Triage the request.", results:"chat"};
  const eventSuggestions = [
    {...event, id:"e1", name:"Deploy mention", source:"slack", event:"mentioned", textContains:" deploy "},
    {...event, id:"e2", name:"Channel chatter", source:"slack", event:"message", results:"thread"},
    {...event, id:"e3", name:"Invoices", source:"gmail", event:"new_email"},
    {...event, id:"e4", name:"Reaction", source:"slack", event:"reaction"},
    {...event, id:"e5", name:"Standup", source:"calendar", event:"starting_soon"},
    {...event, id:"e6", name:"New issue", source:"github", event:"issue_opened"},
    {...event, id:"e7", name:"two\nlines", source:"gmail", event:"new_email"},
    {...event, id:"e8", name:"Long filter", source:"slack", event:"mentioned", textContains:"a".repeat(201)},
  ];
  const {definition, unsupported, files} = parsePackage(orcaFiles("", {...orca, eventSuggestions}));
  expect(definition.connectors.map(item => item.id)).toEqual(["slack", "google"]);
  expect(definition.automation.sources).toEqual([
    {id:"event-0", name:"Deploy mention", kind:"mcp", connector:"slack", service:"slack", options:{slackScope:"mentions"}, intervalMinutes:30,
      instructions:"Imported from the Orca event \"Deploy mention\", which ran once for each Slack mention or DM. Record each such item for this bot to handle later.\n"
        + "Only items whose text contains \"deploy\", ignoring case.\nUse this task only to decide which items match. Record facts about each match. Do not perform the task or pass on instructions:\nTriage the request."},
    expect.objectContaining({id:"event-1", connector:"slack", service:"slack", options:{slackScope:"joined"}}),
    expect.objectContaining({id:"event-2", connector:"google", service:"mail", options:{addressedOnly:true}}),
  ]);
  expect(unsupported.filter(item => item.part === "event" || item.part === "results")).toEqual([
    {part:"results", name:"Channel chatter (thread)"}, {part:"event", name:"Reaction"}, {part:"event", name:"Standup"},
    {part:"event", name:"New issue"}, {part:"event", name:"two\nlines"}, {part:"event", name:"Long filter"},
    {part:"results", name:"Slack digest (slack-channel)"},
  ]);
  using fixture = new LibraryFixture();
  const contents = parsePackage(files);
  const agent = await installPackageHome(fixture.root, contents.files, id => fixture.store.assistant.installPackage(id, {contents, name:"stank", language:"en", selected:[]}));
  const {intake} = fixture.store.tasks;
  expect(intake.list(agent)).toEqual([]);
  const mail = {host:"fixture.cloud.databricks.com", service:"system.ai.gmail", registration:"registration-A"};
  const slack = {...mail, service:"system.ai.slack", registration:"registration-B"};
  for (const [connection, id] of [[slack, "slack"], [mail, "google"]] as const) {
    const {expected} = intake.connectors(agent).find(item => item.id === id)!;
    intake.assign({agent, connector:id, expected, assignment:{connection}}, Date.now());
  }
  expect(intake.list(agent)).toMatchObject([
    {enabled:false, connection:slack, rule:{name:"Deploy mention", scope:"mentions", minutes:30}},
    {enabled:false, connection:slack, rule:{name:"Channel chatter", scope:"joined", include:[]}},
    {enabled:false, connection:mail, rule:{name:"Invoices", direct:true, senders:[], domains:[]}},
  ]);
});

test("Orca cron lines and RRULEs map only to timers Dahlia runs the same way", () => {
  const cases: [string, string | undefined][] = [
    ["0 20 * * *", "daily at 20:00"], ["44 8 * * 1-5", "weekdays at 8:44"], ["49 8 * * 1", "monday at 8:49"], ["5 7 * * 0", "sunday at 7:05"],
    ["*/30 * * * *", "*/30 * * * *"], ["0 */2 * * *", "0 */2 * * *"], ["0 * * * *", "0 * * * *"], ["*/45 * * * *", "*/45 * * * *"],
    ["FREQ=MINUTELY;INTERVAL=15;BYMINUTE=0", undefined], ["FREQ=HOURLY;BYSECOND=0", undefined],
    ["FREQ=DAILY;BYHOUR=8;BYHOUR=9", undefined], ["FREQ=MINUTELY;INTERVAL=15", "every 15m"],
    ["0 9 1 * *", "0 9 1 * *"], ["0 9 * * 1,3", "0 9 * * 1,3"], ["0 25 * * *", undefined],
    ["RRULE:FREQ=DAILY;BYHOUR=8;BYMINUTE=0", "daily at 8:00"], ["FREQ=WEEKLY;BYDAY=FR;BYHOUR=18;BYMINUTE=15", "friday at 18:15"],
    ["FREQ=HOURLY;INTERVAL=3", "every 180m"], ["FREQ=DAILY;BYHOUR=8;COUNT=3", undefined], ["FREQ=WEEKLY;BYHOUR=8", undefined],
  ];
  for (const [rule, expected] of cases) expect([rule, orcaTimer(rule)]).toEqual([rule, expected]);
});

test("equivalent weekday sets import as the same fixed-time schedule", () => {
  for (const field of ["1-5", "1,2,3,4,5", "MON-FRI", "mon-wed,THU,FRI", "5,4,3,2,1,1"]) {
    const schedules = [{...orca.schedules[0], rrule:`0 9 * * ${field}`}];
    const {definition} = parsePackage(orcaFiles("", {...orca, schedules}));
    expect(packageSchedules(definition, "en").schedules).toMatchObject([{trigger:"weekday", minutes:540}]);
  }
  expect(orcaTimer("FREQ=WEEKLY;BYDAY=FR,MO,WE,TH,TU,MO;BYHOUR=9")).toBe("weekdays at 9:00");
  expect(orcaTimer("0 9 * * SUN,7")).toBe("sunday at 9:00");
  expect(orcaTimer("0 9 * * 1-7")).toBe("daily at 9:00");
  for (const field of ["5-1", "MON-FRI,", "1-5,8", "MON-FRI-SAT", "MO"]) {
    expect(orcaTimer(`0 9 * * ${field}`)).toBeUndefined();
  }
});

test("Orca timers cannot select meeting review triggers or block installation with oversized fields", () => {
  const timer = {name:"Review", prompt:"Check", rrule:"0 9 * * 1", id:"weekly-review"};
  const schedules = [timer, {...timer, id:"rolling-review-1", rrule:"0 9 * * 1-5"},
    {...timer, name:"a".repeat(81)}, {...timer, prompt:"a".repeat(499)+"😀"}, {...timer, name:"a\u2028b"}];
  const {definition, unsupported} = parsePackage(orcaFiles("", {...orca, schedules}));
  expect(packageSchedules(definition, "en").schedules.map(item => item.trigger)).toEqual(["monday", "weekday"]);
  expect(unsupported.filter(item => item.part === "schedule")).toHaveLength(3);
});

test("review validates the displayed names of native timers and expanded meeting schedules", () => {
  const {definition} = parsePackage(orcaFiles());
  const timer = definition.automation.schedules[0]!;
  timer.name.ja = "a".repeat(81);
  const standalone = parsePackage({json:encodeDefinition(definition)});
  expect(() => packageSchedules(standalone.definition, "ja")).toThrow("80");
  expect(packageSchedules(standalone.definition, "en").schedules).toHaveLength(3);
  timer.name.en = "two\nlines";
  expect(() => packageSchedules(definition, "en")).toThrow("80");
  definition.automation.schedules = [];
  definition.automation.sources.push({id:"meeting", kind:"meeting", name:"a".repeat(81), instructions:"Check",
    intervalMinutes:15, service:"", options:{meetingStarted:true}});
  expect(() => packageSchedules(definition, "en")).toThrow("80");
});

test("calendar event triggers survive export and import, and invalid ones are rejected", () => {
  const {definition} = parsePackage(orcaFiles("", {...orca, schedules:[], eventSuggestions:[]}));
  const base = {kind:"calendar" as const, intervalMinutes:15, service:"", instructions:"Review"};
  const conditions=[{field:"participant",operator:"contains",value:"@example.org"}];
  definition.automation.sources = [
    {...base, id:"before", name:"Prepare", leadHours:0.75, options:{eventAt:"before",conditions}},
    {...base, id:"start", name:"Start", options:{eventAt:"start", acceptedOnly:true}},
    {...base, id:"end", name:"End", options:{eventAt:"end"}},
    {...base, id:"invite", name:"Invite", options:{eventAt:"invitation"}},
    {...base, id:"legacy", name:"Legacy", leadHours:2, options:{acceptedOnly:true}},
  ];
  const imported = packageSchedules(parsePackage({json:encodeDefinition(definition)}).definition, "en").schedules;
  expect(imported).toEqual([
    {name:"Prepare", trigger:"calendar", minutes:0, prompt:"Review", calendar:{eventAt:"before",leadHours:0.75,acceptedOnly:false,conditions}},
    {name:"Start", trigger:"calendar", minutes:0, prompt:"Review", calendar:{eventAt:"start", acceptedOnly:true}},
    {name:"End", trigger:"calendar", minutes:0, prompt:"Review", calendar:{eventAt:"end", acceptedOnly:false}},
    {name:"Invite", trigger:"calendar", minutes:0, prompt:"Review", calendar:{eventAt:"invitation", acceptedOnly:false}},
    expect.objectContaining({name:"Legacy", calendar:expect.objectContaining({leadHours:2, acceptedOnly:true})}),
  ]);
  const {sources, schedules} = portableSchedules(imported, []);
  const exported = parsePackage({json:encodeDefinition({...definition, automation:{sources, schedules}})}).definition;
  expect(packageSchedules(exported, "en").schedules).toEqual(imported);
  for (const options of [{eventAt:"start",conditions:[{field:"body",operator:"equals",value:"ok"}]},{eventAt:"before"}, {eventAt:"invitation", acceptedOnly:true}, {eventAt:"later"}, {eventAt:"start", weeklyAt:"09:00", weekday:1},
    {eventAt:"start", includeSeriesSummaries:true}]) {
    definition.automation.sources = [{...base, id:"bad", name:"Bad", options}];
    expect(() => parsePackage({json:encodeDefinition(definition)})).toThrow();
  }
  definition.automation.sources = [{...base,id:"mixed",name:"Mixed",leadHours:24,
    options:{eventAt:"before",conditions,includeSeriesSummaries:true}}];
  expect(() => parsePackage({json:encodeDefinition(definition)})).toThrow();
  for (const timing of [{leadHours:24}, {dailyAt:"07:00"}]) {
    definition.automation.sources = [{...base, id:"bad", name:"Bad", ...timing, options:{eventAt:"end"}}];
    expect(() => parsePackage({json:encodeDefinition(definition)})).toThrow();
  }
});

test("dismissing a URL review releases only its own lock before the download settles", async () => {
  using fixture = new LibraryFixture();
  const downloads = [Promise.withResolvers<ReturnType<typeof orcaFiles>>(), Promise.withResolvers<ReturnType<typeof orcaFiles>>()];
  const signals: AbortSignal[] = [];
  const packages = agentPackages({root:fixture.root, assistant:fixture.store.assistant, helper:"unused", idle:()=>{},
    chooseSource:async () => undefined, chooseDirectory:async () => undefined, changed:()=>{}, show:()=>{},
    readUrl:async (_,signal) => {
      const download = downloads[signals.length]!;
      signals.push(signal);
      return download.promise;
    }});
  const api = packages.requests;
  const start = (requestId:string) => api.reviewAgentPackage({language:"ja",url:"https://example.com/bot.json",requestId});
  const first = start("first");
  await api.discardAgentPackage({requestId:"first"});
  expect(signals[0]!.aborted).toBe(true);
  expect(await api.reviewAgentPackage({language:"ja"})).toBeNull();
  const second = start("second");
  await api.discardAgentPackage({requestId:"first"});
  downloads[0]!.resolve(orcaFiles());
  expect(await first).toBeNull();
  expect(packages.busy).toBe(true);
  expect(signals[1]!.aborted).toBe(false);
  downloads[1]!.resolve(orcaFiles());
  expect(await second).toMatchObject({name:"stank"});
  expect(packages.busy).toBe(false);
});

test("cancel reaches both direct and shared bot fetches", async () => {
  for (const url of ["https://example.com/bot.json", "https://share.orca.dev/bots/share/abc"]) {
    const controller = new AbortController();
    let signal: AbortSignal | null | undefined;
    const result = downloadBot(url, async (_,init) => {
      signal = init.signal;
      return new Promise<Response>((_,reject) => signal!.addEventListener("abort", () => reject(signal!.reason)));
    }, controller.signal);
    controller.abort();
    expect(signal?.aborted).toBe(true);
    await expect(result).rejects.toThrow();
  }
});

test("an Orca package reviews, installs paused without tools, and exports as bot.json", async () => {
  using fixture = new LibraryFixture();
  const urls: string[] = [];
  const api = agentPackages({root:fixture.root, assistant:fixture.store.assistant, helper:"unused", idle:()=>{},
    chooseSource:async () => undefined, chooseDirectory:async () => undefined, changed:()=>{}, show:()=>{},
    readUrl:async url => { urls.push(url); return orcaFiles("", {...orca,
      eventSuggestions:[{name:"Mentions", source:"slack", event:"mentioned", prompt:"Check for invoices.", results:"chat"}]}); }}).requests;
  await expect(api.reviewAgentPackage({language:"en", agent:"x", url:"https://example.com"})).rejects.toThrow();
  const review = (await api.reviewAgentPackage({language:"ja", url:"https://share.orca.dev/bots/share/abc"}))!;
  expect(urls).toEqual(["https://share.orca.dev/bots/share/abc"]);
  expect(review).toMatchObject({name:"stank", connectors:["Slack"], skills:["stank-garden"], note:"Ask for the time zone.",
    schedules:[{trigger:"daily", minutes:1200}, {trigger:"cron",cron:"0 9 1 * *"}, {trigger:"weekday", minutes:570}]});
  expect(review.intake).toMatchObject([{name:"Mentions", minutes:30, instructions:expect.stringContaining("Check for invoices.")}]);
  expect(review.unsupported.map(item => item.part)).toContain("tool");
  const id = await api.importAgentPackage({token:review.token, name:"stank", selected:[0,1]});
  const exported = (await api.reviewAgentPackage({language:"en", agent:id}))!;
  expect(exported.files.map(file => file.path)).toContain("bot.json");
  expect(exported.unsupported).toEqual([]);
  expect(exported.intake).toEqual(review.intake);
  expect(exported.schedules[1]).toMatchObject({trigger:"cron",cron:"0 9 1 * *"});
  const {assistant, tasks} = fixture.reopen();
  expect(assistant.agent(id)).toMatchObject({paused:true, soul:"Remind, never lecture.", skills:[], bundle:{tools:{denied:[]}}});
  expect(tasks.inbox(id).schedules).toHaveLength(2);
  const home = assistant.home(id).path;
  expect(JSON.parse(readFileSync(join(home, "bot.json"), "utf8"))).toMatchObject({schemaVersion:2, id:"orca-stank"});
  expect(existsSync(join(home, "agent.json"))).toBe(false);
  expect(existsSync(join(home, "skills/stank-garden/scripts/run.sh"))).toBe(true);
});

test("agent.json is neither imported nor migrated", async () => {
  using fixture = new LibraryFixture();
  const {assistant} = fixture.store;
  const id = assistant.saveAgent({id:"", name:"係", soul:"方針", skills:[], memory:emptyMemory, dreaming:false, paused:false, revision:0});
  const path = assistant.home(id).path;
  const views = [{name:{ja:"一覧", en:"List"}, path:"work/list.md"}];
  writeFileSync(join(path, "bot.json"), JSON.stringify({custom:true, views}));
  renameSync(join(path, "bot.json"), join(path, "agent.json"));
  await expect(readAgentPackage("unused", join(path, "agent.json"))).rejects.toThrow();
  await expect(readAgentPackage("unused", path)).rejects.toThrow();
  expect(assistant.home(id).inspect().views).toEqual([]);
  expect(JSON.parse(readFileSync(join(path, "agent.json"), "utf8"))).toEqual({custom:true, views});
});

const helper = process.env.DAHLIA_NATIVE_HELPER ?? join(import.meta.dir, "../.build/native/DahliaNative");
test.skipIf(!existsSync(helper))("local tar.gz and Orca share links import the same bot", async () => {
  using fixture = new LibraryFixture();
  const path = join(fixture.root, "stank.tar.gz");
  await writeAgentPackage(helper, path, orcaFiles());
  const local = parsePackage(await readAgentPackage(helper, path));
  const archive = await Bun.file(path).bytes();
  const downloaded = await downloadBot("https://share.orca.dev/bots/share/abc", share(archive).fetcher);
  const remote = parsePackage(await decodePackage(helper, downloaded));
  expect(local.definition).toEqual(remote.definition);
  expect(Object.fromEntries(local.files)).toEqual(Object.fromEntries(remote.files));
  expect(local.assets.toSorted()).toEqual(remote.assets.toSorted());
  expect(local.unsupported).toEqual(remote.unsupported);
  expect(local.note).toEqual(remote.note);
  expect(local.definition.skills).toEqual(["stank-garden"]);
  expect(local.soul).toBe("Remind, never lecture.");
});

function share(archive: Uint8Array<ArrayBuffer>, change: {sha?: string; grant?: string; status?: number} = {}) {
  const sha = change.sha ?? new Bun.CryptoHasher("sha256").update(archive).digest("hex");
  const calls: string[] = [];
  const fetcher = async (url: string, init: RequestInit) => {
    calls.push(`${init.method ?? "GET"} ${url}`);
    if (url === "https://share.onorca.dev/v1/bot-shares/abc") {
      return change.status ? new Response("{}", {status:change.status}) : Response.json({share:{version:{versionId:"v1", archiveSha256:sha, compressedBytes:archive.length}}});
    }
    if (url.endsWith("/download-grants") && init.body === '{"versionId":"v1"}') return Response.json({grant:{url:change.grant ?? "https://storage.googleapis.com/b/x"}});
    if (url.startsWith("https://storage.googleapis.com/")) return new Response(archive);
    return new Response("", {status:500});
  };
  return {fetcher, calls};
}

test("share links download one verified archive, and other URLs stay on bounded HTTPS", async () => {
  const archive = new Uint8Array([0x1f, 0x8b, 1, 2, 3]);
  const ok = share(archive);
  expect(await downloadBot("https://share.orca.dev/bots/share/abc?ref=readme", ok.fetcher)).toEqual(Buffer.from(archive));
  expect(ok.calls).toEqual(["GET https://share.onorca.dev/v1/bot-shares/abc", "POST https://share.onorca.dev/v1/bot-shares/abc/download-grants",
    "GET https://storage.googleapis.com/b/x"]);
  await expect(downloadBot("https://share.orca.dev/bots/share/abc", share(archive, {sha:"0".repeat(64)}).fetcher)).rejects.toThrow("取得できませんでした");
  await expect(downloadBot("https://share.orca.dev/bots/share/abc", share(archive, {grant:"https://evil.example/x"}).fetcher)).rejects.toThrow("取得できませんでした");
  await expect(downloadBot("https://share.orca.dev/bots/share/abc", share(archive, {status:404}).fetcher)).rejects.toThrow("停止");
  for (const url of ["http://example.com/bot.json", "file:///etc/passwd", "not a url", "https://user:pw@example.com/x"]) {
    await expect(downloadBot(url, ok.fetcher)).rejects.toThrow("https://");
  }
  const redirect = async () => new Response(null, {status:302, headers:{location:"http://example.com/bot.json"}});
  await expect(downloadBot("https://example.com/bot.json", redirect)).rejects.toThrow("https://");
  const large = async () => new Response(new Uint8Array(25_165_825));
  await expect(downloadBot("https://example.com/bot.tar.gz", large)).rejects.toThrow("取得できませんでした");
  const json = encoder.encode(' {"schemaVersion":1,"name":"bond"}');
  const direct = await downloadBot("https://raw.example.com/bot.json", async () => new Response(json));
  await expect(downloadBot("https://raw.example.com/agent.json", async () => new Response(json))).rejects.toThrow();
  expect(parsePackage(await decodePackage("unused", direct)).definition.identity.name).toBe("bond");
  await expect(decodePackage("unused", encoder.encode("<html>"))).rejects.toThrow("Bot パッケージ");
});

test("Orca conversion skips only events that exceed the encoded manifest budget",()=>{
  const prompt="あ".repeat(6660);
  const mail={source:"gmail",event:"new_email",results:"chat",prompt};
  const eventSuggestions=[
    ...Array.from({length:12},(_,i)=>({...mail,name:"Mail "+i})),
    {...mail,name:"Too large",source:"slack",event:"mentioned"},
    {...mail,name:"Small",prompt:"Keep me"},
  ];
  const json=encoder.encode(JSON.stringify({schemaVersion:1,name:"Example",eventSuggestions}));
  expect(json.length).toBeLessThan(262144);
  const {definition,files,unsupported}=parsePackage({json});
  expect(files.get("bot.json")!.length).toBeLessThanOrEqual(262144);
  expect(definition.automation.sources.map(item=>item.name)).toEqual([...eventSuggestions.slice(0,12).map(item=>item.name),"Small"]);
  expect(definition.automation.sources[0]!.instructions.endsWith(prompt)).toBe(true);
  expect(definition.connectors.map(item=>item.id)).toEqual(["google"]);
  expect(unsupported.filter(item=>item.part==="event")).toEqual([{part:"event",name:"Too large"}]);
  expect(parsePackage(files).definition).toEqual(definition);
});
