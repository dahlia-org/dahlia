import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { databaseName } from "../src/storage/store";
import type { ChatTarget } from "../src/contract/assistant";
import type { MeetingApplication } from "../src/contract/meeting-links";
import type { Model, ToolAccess } from "../src/contract/provider";
import type { SettingsDestination } from "../src/contract/setting-navigation";
import { settingsCatalog } from "../src/main/settings-actions/catalog";
import { prepareSettings } from "../src/main/settings-actions/changes";
import { initial } from "./fixtures/agent-conversation";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const models:Model[] = [{provider:"fixture",model:"text"},{provider:"fixture",model:"vision",vision:true}];
const dark = {id:"appearance.theme",value:"dark"};
const size = {id:"appearance.textSize",value:17};

async function start({store,id}:LibraryFixture,target:ChatTarget={id},searchMeetings?:true) {
  const opened:SettingsDestination[] = [];
  const applications:MeetingApplication[] = [{id:"test.browser",name:"Private app name"},{id:"us.zoom.xos",name:"Zoom",service:"zoom"}];
  const updates:string[] = [];
  const files = {workingDirectory:true,additional:2};
  const reply = Promise.withResolvers<string>();
  const grant = Promise.withResolvers<ToolAccess>();
  const {service,provider} = assistantService(store,async input=>{
    if (input.tools) grant.resolve(input.tools);
    else grant.reject(new Error("Missing tools"));
    return reply.promise;
  },{language:()=>"ja",runtime:{managedPi:true,pluginCount:()=>2,fileAccess:()=>files,launch:()=>({customRegistry:true,variableCount:3})},meetingApplications:async()=>applications,open:async destination=>{opened.push(destination);return true;},
    refresh:(previous,next)=>{expect(store.preferences.read()).toEqual(next);updates.push(previous.theme);}});
  provider.models = async ()=>models;
  const api = service.requests(key=>store.requireMeeting(key));
  const thread = await api.sendChat({...target,prompt:"設定を確認",searchMeetings});
  const tools = await grant.promise;
  const review = async ()=>(await api.conversations({...target,thread})).review;
  const decide = (review:string,allow=true)=>api.reviewTool({...target,thread,review,allow});
  const edit = (...changes:object[])=>Promise.resolve(tools.execute("settings_set",{changes})).then(JSON.parse);
  const finish = async ()=>{reply.resolve("Done");await Bun.sleep(0);};
  return {api,tools,thread,provider,opened,updates,edit,review,decide,finish,applications,files};
}

test("runtime settings report current choices, open concrete locations and never change permissions",async()=>{
  using fixture = new LibraryFixture();
  const {tools,files,opened,edit,finish} = await start(fixture);
  const lookup = async (id:string)=>JSON.parse(await tools.execute("settings_search",{query:id})).settings[0];
  const open = async (id:string)=>JSON.parse(await tools.execute("settings_open",{id}));
  for (const [id,page,current] of [
    ["agents.workingDirectory","files",true],["agents.fileAccess","files",2],
    ["agents.managedPi","runtime",true],["workspace.processingLocation","recording","local"],
  ] as const) {
    expect(await lookup(id)).toMatchObject({id,current,changeable:false,scope:page==="recording" ? "workspace" : "app"});
    expect(await open(id)).toMatchObject({opened:true});
    expect(opened.at(-1)).toEqual({page,focus:id});
    await expect(edit({id,value:false})).rejects.toThrow("Not editable");
  }
  files.workingDirectory=false;
  files.additional=0;
  expect((await lookup("agents.workingDirectory")).current).toBe(false);
  expect((await lookup("agents.fileAccess")).current).toBe(0);
  await finish();
});

test("Pi launch details stay local and chat only reports a count and a custom registry flag",async()=>{
  using fixture = new LibraryFixture();
  const {tools,opened,edit,finish} = await start(fixture);
  for (const [id,current] of [["agents.environment",3],["agents.registry",true],["agents.plugins",2]] as const) {
    const result = JSON.parse(await tools.execute("settings_search",{query:id}));
    expect(result.settings).toMatchObject([{id,current,changeable:false}]);
    await tools.execute("settings_open",{id});
    expect(opened.at(-1)).toEqual({page:id==="agents.plugins" ? "plugins" : "runtime",focus:id});
    await expect(edit({id,value:false})).rejects.toThrow("Not editable");
  }
  await finish();
});

test("the live chat approval method can only be changed by its picker",async()=>{
  using fixture = new LibraryFixture();
  const {tools,api,thread,opened,edit,finish} = await start(fixture);
  const id="agents.approvalMethod";
  const method = async ()=>JSON.parse(await tools.execute("settings_search",{query:id})).settings[0];
  expect(await method()).toMatchObject({current:"autoReview",changeable:false});
  await api.setChatApproval({id:fixture.id,thread,previous:"autoReview",mode:"ask"});
  expect(await method()).toMatchObject({current:"ask"});
  expect(JSON.parse(await tools.execute("settings_open",{id}))).toMatchObject({opened:false,location:"この会話 → 入力欄の承認方法"});
  expect(opened).toHaveLength(0);
  await expect(edit({id,value:"fullAccess"})).rejects.toThrow("Not editable");
  await finish();
});

test("the setting catalog is opt-in, localized, and never projects arbitrary user text or authentication",async()=>{
  using fixture = new LibraryFixture();
  const {preferences} = fixture.store;
  const secret = "sensitive-user-text";
  preferences.save({...preferences.read(),profile:secret,instructions:secret,summaryPrompt:secret,language:secret,
    microphone:secret,calendarSelection:{mac:[secret],google:[secret]},backupLocation:`volume:${secret}.cloud.databricks.com:${crypto.randomUUID()}`});
  const {tools,opened,finish} = await start(fixture,{id:"",scope:"personal"},true);
  const serialized = await tools.execute("settings_search",{});
  expect(serialized).not.toContain(secret);
  expect(serialized).not.toContain("test.browser");
  const entries = JSON.parse(serialized).settings as {id:string;changeable:boolean}[];
  expect(new Set(entries.map(item=>item.id)).size).toBe(entries.length);
  expect(entries.filter(item=>item.changeable).map(item=>item.id)).toEqual([
    "appearance.theme","appearance.language","appearance.textSize","appearance.mainWidth","appearance.chatWidth",
    "appearance.menuBar.todayEvents","appearance.menuBar.eventTitle","appearance.menuBar.countdown",
    "calendar.allDay","calendar.withoutOtherAttendees","calendar.withoutMeetingURL","calendar.unconfirmed",
    "calendar.declined","calendar.outOfOffice","meetingLinks.default","meetingLinks.googleMeet","meetingLinks.zoom","meetingLinks.teams","meetingLinks.slack",
    "summary.style","summary.model","summary.reasoningEffort","summary.fallbackModel",
    "summary.imageModel","summary.imageFallbackModel",
  ]);
  expect(entries.find(item=>item.id==="general.audioRetention")).toMatchObject({current:3,changeable:false});
  expect(entries.find(item=>item.id==="backups.destination")).toMatchObject({current:"volume",changeable:false});
  expect(entries.find(item=>item.id==="appearance.languageScope")).toMatchObject({current:"selected",changeable:false});
  expect(entries.find(item=>item.id==="appearance.enabledLanguages")).toMatchObject({current:"ja, en",changeable:false});
  expect(entries.find(item=>item.id==="meetings.notificationPresentation")).toMatchObject({current:"systemNotification",changeable:false});
  expect(entries.find(item=>item.id==="meetings.meetingDetection")).toMatchObject({current:true,changeable:false});
  expect(entries.find(item=>item.id==="meetings.microphoneNotifications")).toMatchObject({current:false,changeable:false});
  expect(entries.find(item=>item.id==="meetings.calendarNotifications")).toMatchObject({current:false,changeable:false});
  expect(entries.find(item=>item.id==="meetings.subtitleTranslation")).toMatchObject({current:false,changeable:false});
  expect(entries.find(item=>item.id==="meetings.subtitleTranslationLanguage")).toMatchObject({current:"en-US",changeable:false});
  expect(entries.find(item=>item.id==="meetings.screenshotWindow")).toMatchObject({current:false,changeable:false});
  expect(entries.find(item=>item.id==="meetings.analyzeCaptures")).toMatchObject({current:false,changeable:false});
  expect(entries.find(item=>item.id==="agents.memory")).toMatchObject({current:true,changeable:false});
  expect(entries.find(item=>item.id==="agents.memoryReview")).toMatchObject({current:true,changeable:false});
  expect(entries.find(item=>item.id==="agents.chatEffort")).toMatchObject({current:"",options:[""],changeable:false});
  expect(entries.find(item=>item.id==="summary.imageModel")).toMatchObject({options:["","fixture/vision"]});
  expect(JSON.parse(await tools.execute("settings_search",{query:"ＤＡＲＫ mode"})).settings).toMatchObject([
    {label:"テーマ",id:dark.id,current:"system",location:"設定 → 外観",applies:"now"},
  ]);
  expect(await tools.execute("query_meetings",{})).toContain("朝会");
  await tools.execute("settings_open",{id:"general.audioRetention"});
  await tools.execute("settings_open",{id:"general.permissions"});
  await tools.execute("settings_open",{id:"appearance.enabledLanguages"});
  await tools.execute("settings_open",{id:"agents.memoryReview"});
  await tools.execute("settings_open",{id:"agents.chatEffort"});
  expect(opened).toEqual([{page:"general",focus:"general.audioRetention"},{page:"permissions",focus:"general.permissions"},
    {page:"recording",focus:"appearance.enabledLanguages"},{page:"memory",focus:"agents.memoryReview"},
    {page:"models",focus:"agents.chatEffort"}]);
  expect(entries.find(item=>item.id==="general.permissions")).not.toHaveProperty("current");
  await expect(Promise.resolve(tools.execute("settings_open",{id:"mcp"}))).rejects.toThrow();
  await finish();
  expect(()=>tools.execute("settings_search",{})).toThrow();
});

test("targeted link settings expose only eligible IDs, recheck installation at approval and support guarded undo",async()=>{
  using fixture = new LibraryFixture();
  const {tools,opened,applications,edit,review,decide,finish} = await start(fixture);
  const zoom = {id:"meetingLinks.zoom",value:"application:us.zoom.xos"};
  const browser = {id:"meetingLinks.default",value:"application:test.browser"};
  const matches = await tools.execute("settings_search",{query:"Zoom"});
  expect(matches).not.toContain("Private app name");
  expect(JSON.parse(matches).settings).toMatchObject([{id:zoom.id,current:"inherit",options:["inherit","system",browser.value,zoom.value]}]);
  await tools.execute("settings_open",{id:zoom.id});
  expect(opened).toEqual([{page:"meetingLinks",focus:zoom.id}]);
  await expect(edit({...zoom,id:"meetingLinks.teams"},dark)).rejects.toThrow();
  expect(await review()).toBeUndefined();
  const pending = edit(browser,zoom);
  await Bun.sleep(0);
  const card = (await review())!;
  expect(card).toMatchObject({changes:[{id:browser.id,before:"system",after:browser.value},{id:zoom.id,before:"inherit",after:zoom.value}]});
  expect(fixture.store.preferences.read().meetingLinkDefault).toBe("system");
  applications.pop();
  await decide(card.id);
  expect(await pending).toMatchObject({applied:[{id:browser.id}],conflicts:[{id:zoom.id,current:"inherit"}]});
  expect(fixture.store.preferences.read().meetingLinkDefault).toBe(browser.value);
  applications.pop();
  const undo = edit({id:browser.id,value:"system",expected:browser.value});
  await decide((await review())!.id);
  expect((await undo).applied).toHaveLength(1);
  await finish();
  expect(fixture.reopen().preferences.read().meetingLinkDefault).toBe("system");
});

test("validation rejects the whole proposal before approval and workspace binding is mandatory",async()=>{
  using fixture = new LibraryFixture();
  const {edit,review,finish} = await start(fixture);
  for (const invalid of [dark,{...size,value:"17"},{...size,value:19},{...size,hidden:true},
    {id:"general.audioRetention",value:1},{id:"agents.customInstructions",value:"replace"},{id:"agents.continueAfterRestart",value:false},
    {id:"agents.memory",value:false},{id:"agents.memoryReview",value:false},{id:"agents.chatEffort",value:"high"},
    {id:"__proto__",value:true},
    {id:"workspace.outputLanguage",value:"en"},{id:"workspace.outputLanguage",value:"en",workspace:"wrong"},
    {id:"summary.imageModel",value:"fixture/text"},{id:"summary.model",value:"other/text"}]) {
    await expect(edit(dark,invalid)).rejects.toThrow();
    expect(await review()).toBeUndefined();
  }
  expect(await edit(dark,{...size,expected:15})).toEqual({applied:[],conflicts:[{id:size.id,current:14}]});
  expect(fixture.store.preferences.read().theme).toBe("system");
  await finish();
});

test("the originating thread approves a diff once, skips stale values, preserves unrelated edits and guards undo",async()=>{
  using fixture = new LibraryFixture();
  const {preferences,workspace} = fixture.store;
  const {edit,review,decide,api,updates,finish} = await start(fixture);
  const pending = edit(dark,size,{id:"workspace.outputLanguage",workspace,value:"en"});
  const card = (await review())!;
  expect(card).toMatchObject({kind:"settings",changes:[{id:dark.id,before:"system",after:"dark"},{id:size.id,before:14,after:17},{id:"workspace.outputLanguage",before:"ja",after:"en"}]});
  expect(()=>api.reviewTool({id:fixture.id,thread:"other",review:card.id,allow:true})).toThrow();
  expect(preferences.read().theme).toBe("system");
  preferences.save({...preferences.read(),textSize:16,profile:"edited"});
  await decide(card.id);
  expect(()=>decide(card.id)).toThrow();
  const receipt = await pending;
  expect(receipt.conflicts).toEqual([{id:size.id,current:16}]);
  expect(receipt.applied).toMatchObject([{id:dark.id,before:"system",after:"dark"},{id:"workspace.outputLanguage",workspace,before:"ja",after:"en"}]);
  expect(preferences.read()).toMatchObject({theme:"dark",textSize:16,profile:"edited",language:"English"});
  expect(updates).toEqual(["system"]);
  const undo = edit({id:dark.id,value:"system",expected:"dark"},{id:"workspace.outputLanguage",workspace,value:"ja",expected:"en"});
  await decide((await review())!.id);
  expect((await undo).applied).toHaveLength(2);
  await finish();
  expect(fixture.reopen().preferences.read()).toMatchObject({theme:"system",textSize:16,profile:"edited",language:"日本語"});
});

test("a denial, cancellation, completed turn or cancellation during model recheck cannot write",async()=>{
  for (const mode of ["deny","interrupt","end","late"]) {
    using fixture = new LibraryFixture();
    const {edit,api,thread,review,decide,finish,provider} = await start(fixture);
    const target={id:fixture.id,thread};
    const runId=(await api.conversations(target)).runId!;
    const pending = edit(dark,{id:"summary.model",value:"fixture/text"}).catch(()=>({applied:[]}));
    await Bun.sleep(0);
    const card = (await review())!;
    if (mode==="end") await finish();
    if (mode==="interrupt") await api.interrupt({...target,runId});
    if (mode==="deny") await decide(card.id,false);
    if (mode==="late") {
      const deferred = Promise.withResolvers<Model[]>();
      provider.models = ()=>deferred.promise;
      await decide(card.id);
      await Bun.sleep(0);
      await api.interrupt({...target,runId});
      deferred.resolve(models);
    }
    expect((await pending).applied).toEqual([]);
    if (mode==="deny") await expect(edit(dark)).rejects.toThrow();
    expect(fixture.store.preferences.read()).toMatchObject({theme:"system",summaryModel:""});
    await finish();
  }
});

test("agent language is scoped and updates only its durable field together with preferences",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const id = store.assistant.saveAgent(initial);
  const other = store.assistant.saveAgent({...initial,name:"Different"});
  const {tools,thread,opened,review,edit,decide,finish} = await start(fixture,{scope:"agent",id});
  expect(JSON.parse(await tools.execute("settings_search",{scope:"agent",query:"agent.language"})).settings).toMatchObject([{id:"agent.language",agent:id,current:"english"}]);
  await tools.execute("settings_open",{id:"agent.language"});
  expect(opened).toEqual([{page:"agent",agent:id,thread,focus:"agent.language"}]);
  await expect(edit({id:"agent.language",agent:other,value:"japanese"})).rejects.toThrow();
  const pending = edit(dark,{id:"agent.language",agent:id,value:"japanese"});
  await decide((await review())!.id);
  expect((await pending).applied).toHaveLength(2);
  expect(JSON.parse(await tools.execute("settings_search",{scope:"agent",query:"agent.language"})).settings).toMatchObject([{agent:id,current:"japanese"}]);
  await finish();
  const reopened = fixture.reopen();
  expect(reopened.assistant.agent(id)).toMatchObject({language:"日本語",revision:2,soul:initial.soul});
  expect(reopened.assistant.agent(other).language).toBe("English");
  expect(reopened.preferences.read().theme).toBe("dark");
});

test("worker rules are scoped, openable and read-only without exposing patterns, package sources or instructions",async()=>{
  using fixture=new LibraryFixture();
  const secret="private-connector";
  const id=fixture.store.assistant.saveAgent({...initial,smartRouting:false,workerDenied:["get_*",`mcp__${secret}__*`],soul:secret});
  const other=fixture.store.assistant.saveAgent({...initial,name:"Other"});
  const {tools,opened,review,thread,edit,finish}=await start(fixture,{scope:"agent",id});
  const ids=["agent.smartRouting","agent.allowedTools","agent.disallowedTools","agent.workerDeniedTools"];
  for (const key of ids) {
    const result=await tools.execute("settings_search",{query:key});
    expect(result).not.toContain(secret);
    expect(JSON.parse(result).settings).toMatchObject([{id:key,agent:id,changeable:false}]);
    await tools.execute("settings_open",{id:key});
    await expect(edit({id:key,agent:id,value:true})).rejects.toThrow();
  }
  expect(opened).toEqual(ids.map(focus=>({page:"agent",agent:id,thread,focus})));
  expect(await review()).toBeUndefined();
  await expect(Promise.resolve(tools.execute("settings_search",{agent:other,query:ids[1]}))).rejects.toThrow();
  await expect(Promise.resolve(tools.execute("settings_open",{agent:other,id:ids[1]}))).rejects.toThrow();
  const rules=JSON.parse(await tools.execute("settings_search",{query:"workerDeniedTools"})).settings;
  expect(rules).toMatchObject([{current:2,meetingTools:["query_meetings","query_projects"]}]);
  expect(JSON.parse(await tools.execute("settings_search",{query:"smartRouting"})).settings).toMatchObject([{current:false}]);
  await finish();
});

test("worker approval can be inspected and opened only for the current agent, never edited through chat",async()=>{
  using fixture=new LibraryFixture();
  const id=fixture.store.assistant.saveAgent({...initial,workerApprovalEdit:{previous:"autoReview",mode:"ask"}});
  const other=fixture.store.assistant.saveAgent({...initial,name:"Other"});
  const {tools,opened,review,thread,edit,finish}=await start(fixture,{scope:"agent",id});
  const key="agent.workerApproval";
  expect(JSON.parse(await tools.execute("settings_search",{query:key})).settings).toMatchObject([{id:key,agent:id,current:"ask",changeable:false}]);
  await tools.execute("settings_open",{id:key});
  expect(opened).toEqual([{page:"agent",agent:id,thread,focus:key}]);
  await expect(Promise.resolve(tools.execute("settings_search",{agent:other,query:key}))).rejects.toThrow();
  await expect(edit({id:key,agent:id,value:"fullAccess"})).rejects.toThrow("Not editable");
  expect(await review()).toBeUndefined();
  expect(fixture.store.assistant.agent(id).workerApproval).toBe("ask");
  await finish();
});

test("permission search distinguishes a missing allowlist, an empty list, inherited worker rules and unreadable overrides",async()=>{
  using fixture=new LibraryFixture();
  const id=fixture.store.assistant.saveAgent({...initial,workerDenied:["query_projects"]});
  const empty=fixture.store.assistant.saveAgent({...initial,name:"Empty"});
  const broken=fixture.store.assistant.saveAgent({...initial,name:"Broken"});
  const invalid=fixture.store.assistant.saveAgent({...initial,name:"Invalid"});
  const policy={allowed:["query_*","get_*","private-source"],denied:["get_meetings"],workers:{denied:["get_meeting_transcript"]}};
  fixture.store.close();
  {
    using db=new Database(join(fixture.root,databaseName));
    for (const [agent,definition] of [[id,{tools:policy}],[empty,{tools:{...policy,allowed:[]}}],[invalid,{}]] as const) {
      db.run("INSERT INTO agent_packages(agent,definition,assets,instructions) VALUES (?,?,?,?)",
        [agent,JSON.stringify(definition),"{}","private-source"]);
    }
    db.run("UPDATE agents SET workerDenied='bad' WHERE id=?",[broken]);
  }
  fixture.reopen();
  const {tools,finish}=await start(fixture,{id:"",scope:"personal"});
  const read=async(query:string,agent=id)=>{
    const result=await tools.execute("settings_search",{query,agent});
    expect(result).not.toContain("private-source");
    return JSON.parse(result).settings[0];
  };
  expect(await read("agent.allowedTools",broken)).toMatchObject({current:"unrestricted"});
  expect(await read("agent.allowedTools")).toMatchObject({current:3,meetingTools:["query_meetings","query_projects","get_meeting_transcript"]});
  expect(await read("agent.disallowedTools")).toMatchObject({current:1,changeable:false});
  expect(await read("agent.workerDeniedTools")).toMatchObject({current:1,meetingTools:["query_meetings"]});
  expect(await read("agent.allowedTools",empty)).toMatchObject({current:0,meetingTools:[]});
  expect(await read("agent.workerDeniedTools",broken)).toMatchObject({current:"unavailable",meetingTools:[]});
  await expect(read("agent.allowedTools",invalid)).rejects.toThrow();
  await finish();
});

test("the empty agent language choice restores automatic responses with approval, preserving SOUL and the app language",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const id=store.assistant.saveAgent(initial);
  const previous=store.preferences.read().appLanguage;
  const {tools,edit,review,decide,finish}=await start(fixture,{scope:"agent",id});
  const change=edit({id:"agent.language",agent:id,value:"",expected:"english"});
  const request=(await review())!;
  expect(store.assistant.agent(id).language).toBe("English");
  await decide(request.id);
  expect((await change).applied).toMatchObject([{id:"agent.language",before:"english",after:""}]);
  expect(JSON.parse(await tools.execute("settings_search",{scope:"agent",query:"agent.language"})).settings).toMatchObject([{current:""}]);
  await finish();
  const reopened=fixture.reopen();
  expect(reopened.assistant.agent(id)).toMatchObject({language:"auto",soul:initial.soul});
  expect(reopened.preferences.read().appLanguage).toBe(previous);
});

test("a renamed agent cannot be targeted by an old proposal even if its previous name is reused",()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const id = store.assistant.saveAgent(initial);
  const proposal = prepareSettings(store,[],[dark,{id:"agent.language",agent:initial.name,value:"japanese"}]);
  store.assistant.saveAgent({...store.assistant.agent(id),name:"Another"});
  const other = store.assistant.saveAgent(initial);
  const {result} = proposal.commit!([]);
  expect(result.conflicts).toMatchObject([{id:"agent.language",agent:id}]);
  expect(result.applied).toMatchObject([{id:dark.id}]);
  expect(store.assistant.agent(id).language).toBe("English");
  expect(store.assistant.agent(other).language).toBe("English");
});

test("models are revalidated at commit, and live image sharing is not reset by a setting change",()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const image = {id:"summary.imageModel",value:"fixture/vision"};
  const proposal = prepareSettings(store,models,[dark,image]);
  expect(proposal.commit!([]).result.conflicts).toMatchObject([{id:image.id},{id:"summary.imageFallbackModel"}]);
  expect(store.preferences.read()).toMatchObject({theme:"dark",imageModel:""});
  prepareSettings(store,models,[image]).commit!(models);
  store.preferences.save({...store.preferences.read(),liveCanvas:true});
  const catalog = settingsCatalog(store.preferences.read(),models);
  expect(catalog.find(item=>item.id===image.id)?.reason).toBeTruthy();
  expect(()=>prepareSettings(store,models,[{...image,value:""}])).toThrow();
  expect(store.preferences.read()).toMatchObject({liveCanvas:true,imageProvider:"fixture",imageModel:"vision"});
  store.preferences.save({...store.preferences.read(),liveCanvas:false,analyzeCaptures:true},"account");
  for (const id of ["summary.imageModel","summary.imageFallbackModel","meetings.analyzeCaptures"]) {
    expect(settingsCatalog(store.preferences.read(),models).find(item=>item.id===id)?.reason).toBeTruthy();
    expect(()=>prepareSettings(store,models,[{id,value:id==="meetings.analyzeCaptures" ? false : ""}])).toThrow();
  }
});

const choices:Model[] = [...models,{provider:"other",model:"reasoning",levels:["low","high"]},
  {provider:"other",model:"photo",vision:true,levels:["low"]}];
const primary = {id:"summary.model",value:"reasoning"};
const effort = {id:"summary.reasoningEffort",value:"high"};
const fallback = {id:"summary.fallbackModel",value:"fixture/text"};

const automatic = {id:"agent.unattendedModel",value:"reasoning"};
const thinking = {id:"agent.unattendedEffort",value:"high"};
const intakeModel = {id:"agent.intakeModel",value:"reasoning"};
const intakeEffort = {id:"agent.intakeEffort",value:"low"};

test("a missing catalog permits removing an override but never authorizes a new destination",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const id = store.assistant.saveAgent(initial);
  const {edit,review,decide,provider,finish} = await start(fixture,{scope:"agent",id});
  const choice = {provider:"other",model:"reasoning",thinking:"high"} as const;
  store.assistant.saveModels(id,{unattended:{expected:null,choice}});
  const unavailable = async()=>{throw new Error("Offline");};
  provider.models = unavailable;
  await expect(edit({...automatic,value:"photo"})).rejects.toThrow();
  const reset = edit({...automatic,value:""});
  await Bun.sleep(0);
  await decide((await review())!.id);
  expect((await reset).applied).toHaveLength(2);
  expect(store.preferences.agentModels(id).unattended).toBeNull();
  provider.models = async()=>choices;
  const pending = edit(dark,automatic,thinking);
  await Bun.sleep(0);
  provider.models = unavailable;
  await decide((await review())!.id);
  const result = await pending;
  expect(result.applied).toMatchObject([{id:dark.id}]);
  expect(result.conflicts).toHaveLength(2);
  expect(store.preferences.agentModels(id).unattended).toBeNull();
  await finish();
});

test("agent model search, targeted reveal and undo work in the same manual turn without changing the conversation",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const id = store.assistant.saveAgent(initial);
  const other = store.assistant.saveAgent({...initial,name:"Another"});
  const {edit,review,decide,tools,opened,provider,thread,finish} = await start(fixture,{scope:"agent",id});
  provider.models = async()=>choices;
  const search = async()=>JSON.parse(await tools.execute("settings_search",{scope:"agent",modelQuery:"Reas"})).settings;
  expect(await search()).toMatchObject([{id:"agent.language"},
    {id:automatic.id,agent:id,current:"",options:["","other/reasoning"],levelsByModel:{"other/reasoning":["low","high"]}},
    {id:thinking.id,agent:id,current:"",options:[""]},
    {id:intakeModel.id,agent:id,current:"",options:["","other/reasoning"],levelsByModel:{"other/reasoning":["low","high"]}},
    {id:intakeEffort.id,agent:id,current:"",options:[""]},
    {id:"agent.smartRouting",current:true},{id:"agent.workerApproval",current:"autoReview"},{id:"agent.allowedTools",current:"unrestricted"},
    {id:"agent.disallowedTools",current:0},{id:"agent.workerDeniedTools",current:0}]);
  await tools.execute("settings_open",{id:thinking.id});
  expect(opened).toEqual([{page:"agent",agent:id,thread,focus:thinking.id}]);
  await expect(edit({...automatic,agent:other})).rejects.toThrow();
  await expect(edit(thinking)).rejects.toThrow();
  const pending = edit(automatic,thinking);
  await Bun.sleep(0);
  const proposal = (await review())!;
  expect(proposal).toMatchObject({changes:[{id:automatic.id,agent:initial.name,after:"other/reasoning",applies:"automation"},
    {id:thinking.id,after:"high",applies:"automation"}]});
  expect(store.preferences.agentModels(id).unattended).toBeNull();
  await decide(proposal.id);
  const {applied} = await pending;
  expect(applied).toHaveLength(2);
  expect(store.assistant.agent(id).revision).toBe(1);
  expect((await search())[2]).toMatchObject({current:"high",options:["","low","high"]});
  const undo = edit(...applied.map(({id,agent,before,after}:{id:string;agent:string;before:string;after:string})=>({id,agent,value:before,expected:after})));
  await Bun.sleep(0);
  await decide((await review())!.id);
  expect((await undo).applied).toHaveLength(2);
  expect(store.preferences.agentModels(id).unattended).toBeNull();
  expect(store.preferences.read()).not.toHaveProperty("unattendedModel");
  await finish();
});

test("intake review, navigation and undo are scoped to new sources, separately from scheduled work",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const id=store.assistant.saveAgent(initial);
  const {edit,review,decide,tools,opened,provider,thread,finish}=await start(fixture,{scope:"agent",id});
  provider.models=async()=>choices;
  await tools.execute("settings_open",{id:intakeEffort.id});
  expect(opened).toEqual([{page:"agent",agent:id,thread,focus:intakeEffort.id}]);
  await expect(edit(intakeEffort)).rejects.toThrow();
  const pending=edit(intakeModel,intakeEffort,automatic,thinking);
  await Bun.sleep(0);
  const proposal=(await review())!;
  expect(proposal).toMatchObject({changes:[{id:automatic.id},{id:thinking.id},
    {id:intakeModel.id,applies:"intake",after:"other/reasoning"},{id:intakeEffort.id,applies:"intake",after:"low"}]});
  expect(store.preferences.agentModels(id).intake).toBeNull();
  store.assistant.saveModels(id,{unattended:{expected:null,choice:models[0]!}});
  await decide(proposal.id);
  const {applied,conflicts}=await pending;
  expect(conflicts).toMatchObject([{id:automatic.id},{id:thinking.id}]);
  expect(applied).toMatchObject([{id:intakeModel.id},{id:intakeEffort.id}]);
  expect(store.preferences.agentModels(id)).toMatchObject({intake:{model:"reasoning",thinking:"low"},unattended:models[0]!});
  const results=JSON.parse(await tools.execute("settings_search",{scope:"agent"})).settings;
  expect(results.find((field:{id:string})=>field.id===intakeEffort.id)).toMatchObject({current:"low",options:["","low","high"]});
  provider.models=async()=>{throw new Error("offline");};
  const reset=edit({...intakeModel,value:""});
  await Bun.sleep(0);
  await decide((await review())!.id);
  expect((await reset).applied).toHaveLength(2);
  expect(store.preferences.agentModels(id)).toMatchObject({intake:null,unattended:models[0]!});
  await finish();
});

test("automatic model groups are independent by agent, but model and effort never commit separately",()=>{
  for (const mode of ["change","levels"]) {
    using fixture = new LibraryFixture();
    const {store} = fixture;
    const agent = store.assistant.saveAgent(initial);
    const other = store.assistant.saveAgent({...initial,name:"Another"});
    const proposal = prepareSettings(store,choices,[dark,{...automatic,agent},{...thinking,agent},
      {id:"agent.language",agent,value:"japanese"},{...automatic,agent:other,value:"photo"},
      {id:"agent.language",agent:other,value:"french"}]);
    if (mode==="change") store.assistant.saveModels(agent,{unattended:{expected:null,choice:models[0]!}});
    const available = mode==="change" ? choices : choices.map(item=>({...item,levels:[]}));
    const {result,agents} = proposal.commit!(available);
    expect(agents).toHaveLength(2);
    expect(result.conflicts).toMatchObject([{id:automatic.id,agent},{id:thinking.id,agent}]);
    expect(result.applied).toHaveLength(5);
    expect(store.assistant.agent(agent)).toMatchObject({language:"日本語",revision:2});
    expect(store.preferences.agentModels(agent).unattended).toEqual(mode==="change" ? models[0]! : null);
    expect(store.assistant.agent(other)).toMatchObject({language:"Français",revision:2});
    expect(store.preferences.agentModels(other).unattended).toEqual({provider:"other",model:"photo"});
    expect(store.preferences.read().theme).toBe("dark");
  }
});

test("clearing an automation removes effort, changing its model validates retained effort, and stale undo never reroutes work",()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent(initial);
  const context = {...store,agent};
  prepareSettings(context,choices,[automatic,thinking]).commit!(choices);
  expect(()=>prepareSettings(context,choices,[dark,{...automatic,value:"photo"}])).toThrow();
  const reset = prepareSettings(context,choices,[{...automatic,value:""}]);
  expect(reset.review!.changes).toMatchObject([{id:automatic.id,after:""},{id:thinking.id,after:""}]);
  const change = prepareSettings(context,choices,[{...thinking,value:"low"}]);
  expect(change.commit!(choices).result.applied).toMatchObject([{id:automatic.id,after:"other/reasoning"},{id:thinking.id,after:"low"}]);
  expect(reset.commit!(choices).result.conflicts).toHaveLength(2);
  expect(store.preferences.agentModels(agent).unattended?.thinking).toBe("low");
  expect(prepareSettings(context,[],[{...automatic,value:""}]).commit!([]).result.applied).toHaveLength(2);
  expect(store.preferences.agentModels(agent).unattended).toBeNull();
});

test("model review shows the actual diff, guards all three values and can be undone",async()=>{
  using fixture = new LibraryFixture();
  const {preferences} = fixture.store;
  const {edit,review,decide,finish,provider} = await start(fixture);
  provider.models = async()=>choices;
  preferences.save({...preferences.read(),summaryProvider:"fixture",summaryModel:"vision",summaryFallbackProvider:"other",summaryFallbackModel:"reasoning"});
  const pending = edit(primary,effort);
  await Bun.sleep(0);
  const card = (await review())!;
  expect(card).toMatchObject({changes:[{id:primary.id,before:"fixture/vision",after:"other/reasoning"},
    {id:effort.id,before:"",after:"high"},{id:fallback.id,before:"other/reasoning",after:""}]});
  await decide(card.id);
  const {applied} = await pending;
  expect(applied).toHaveLength(3);
  expect(preferences.read()).toMatchObject({summaryThinking:"high",summaryModel:"reasoning",summaryFallbackModel:""});
  const undo = edit(...applied.map(({id,before,after}:{id:string;before:string;after:string})=>({id,value:before,expected:after})));
  await Bun.sleep(0);
  await decide((await review())!.id);
  expect((await undo).applied).toHaveLength(3);
  await finish();
  expect(fixture.reopen().preferences.read()).toMatchObject({summaryThinking:"",summaryModel:"vision",summaryFallbackModel:"reasoning"});
});

test("a concurrent effort edit or lost capability skips the whole model group but not the theme",()=>{
  for (const mode of ["edit","capability"]) {
    using fixture = new LibraryFixture();
    const {store} = fixture;
    prepareSettings(store,choices,[primary]).commit!(choices);
    const proposal = prepareSettings(store,choices,[dark,effort,fallback]);
    expect(proposal.review?.changes.map(change=>change.id)).toEqual([dark.id,effort.id,fallback.id]);
    if (mode==="edit") store.preferences.save({...store.preferences.read(),summaryThinking:"low"});
    const available = mode==="edit" ? choices : choices.map(choice=>({...choice,levels:[]}));
    const {result} = proposal.commit!(available);
    expect(result.conflicts.map(conflict=>conflict.id)).toEqual([primary.id,effort.id,fallback.id]);
    expect(result.applied).toMatchObject([{id:dark.id}]);
    expect(store.preferences.read()).toMatchObject({theme:"dark",summaryFallbackModel:"",summaryThinking:mode==="edit" ? "low" : ""});
  }
});

test("implicit, qualified and short model names compare by identity and retained choices are validated on change",()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  store.preferences.save({...store.preferences.read(),provider:"other",model:"reasoning",summaryThinking:"high",
    summaryFallbackProvider:"fixture",summaryFallbackModel:"text"});
  expect(()=>prepareSettings(store,choices,[dark,{...fallback,value:"other/reasoning"}])).toThrow();
  expect(()=>prepareSettings(store,choices,[dark,{...primary,value:"photo"}])).toThrow();
  expect(()=>prepareSettings(store,choices,[dark,{...effort,value:"medium"}])).toThrow();
  expect(()=>prepareSettings(store,[...choices,{provider:"another",model:"reasoning"}],[primary])).toThrow();
  expect(store.preferences.read().theme).toBe("system");
  const proposal = prepareSettings(store,choices,[primary]);
  expect(proposal.review?.changes).toHaveLength(1);
  expect(proposal.commit!(choices).result.applied).toMatchObject([{after:"other/reasoning"},{after:"high"},{after:"fixture/text"}]);
  const keep = prepareSettings(store,choices,[{...primary,value:"photo"},{...effort,value:"low"},fallback]);
  expect(keep.commit!(choices).result.applied).toMatchObject([{after:"other/photo"},{after:"low"},{after:"fixture/text"}]);
  const unchanged = {...fallback,expected:fallback.value};
  const reduced = choices.filter(item=>item.model!=="text");
  expect(()=>prepareSettings(store,reduced,[primary,unchanged])).toThrow();
  const clearEffort = prepareSettings(store,reduced,[{...effort,value:""},unchanged]);
  expect(clearEffort.commit!(reduced).result.applied).toHaveLength(3);
});

test("vision alternatives require a different image model and cannot change after sharing starts",()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const image = {id:"summary.imageModel",value:"vision"};
  const other = {id:"summary.imageFallbackModel",value:"photo"};
  for (const value of ["fixture/vision","text"]) expect(()=>prepareSettings(store,choices,[image,{...other,value}])).toThrow();
  prepareSettings(store,choices,[image,other]).commit!(choices);
  const proposal = prepareSettings(store,choices,[{...image,value:"photo"}]);
  expect(proposal.review?.changes).toMatchObject([{after:"other/photo"},{after:""}]);
  store.preferences.save({...store.preferences.read(),summaryImages:true});
  expect(proposal.commit!(choices).result.conflicts).toHaveLength(2);
  expect(store.preferences.read()).toMatchObject({imageModel:"vision",imageFallbackModel:"photo",summaryImages:true});
});

test("model search caps results, filters alternatives and reports supported reasoning",async()=>{
  using fixture = new LibraryFixture();
  const {tools,provider,finish} = await start(fixture);
  provider.models = async()=>[...choices,{provider:"fixture",model:"mock",levels:["medium"]},
    ...Array.from({length:49},(_,index)=>({provider:"fixture",model:`sample-${index}`}))];
  prepareSettings(fixture.store,choices,[primary]).commit!(choices);
  const search = async(query:string,modelQuery?:string)=>JSON.parse(await tools.execute("settings_search",{query,modelQuery})).settings[0];
  const all = await search(primary.id);
  expect(all.options).toHaveLength(41);
  expect(all.optionsTruncated).toBe(true);
  expect((await search(primary.id,"SAMPLE-48")).options).toEqual(["","fixture/sample-48"]);
  expect((await search(fallback.id,"other")).options).toEqual(["","other/photo"]);
  expect((await search(effort.id)).options).toEqual(["","low","high"]);
  expect(await search("agents.chatEffort")).toMatchObject({options:["","medium"],changeable:false});
  await finish();
});
