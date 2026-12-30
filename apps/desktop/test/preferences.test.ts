import {afterEach, beforeEach, expect, test} from "bun:test";
import {mkdtempSync, rmSync} from "node:fs";
import {tmpdir} from "node:os";
import {join} from "node:path";
import {initial} from "./fixtures/agent-conversation";
import {initialRule} from "../src/contract/intake";
import {disconnectModels} from "../src/contract/model-preferences";
import {preferenceRequests} from "../src/main/preferences";
import {storageLocations} from "../src/main/storage-locations";
import {Database} from "bun:sqlite";
import {appearanceOf, defaultAppearance} from "../src/contract/appearance";
import {databaseName, Store} from "../src/storage/store";
import {autosave} from "../src/ui/settings/autosave";
import {mergePreferences,resolvePreferences,updateDraft} from "../src/ui/settings/preference-draft";

let root: string, store: Store;
beforeEach(() => {
  root = mkdtempSync(join(tmpdir(), "dahlia-preferences-"));
  store = new Store(root);
});
afterEach(() => {
  store.close();
  rmSync(root, {recursive:true, force:true});
});

test("a single saved palette applies to both schemes until they are edited independently", () => {
  store.preferences.save(store.preferences.read());
  store.close();
  const db = new Database(join(root, databaseName));
  db.run("UPDATE preferences SET value=?", [JSON.stringify({colorTheme:"ocean"})]);
  db.close();
  store = new Store(root);
  expect(store.preferences.read()).toMatchObject({lightColorTheme:"ocean",darkColorTheme:"ocean"});
  store.preferences.save({...store.preferences.read(),darkColorTheme:"rose"});
  store.close();
  store = new Store(root);
  expect(appearanceOf(store.preferences.read())).toMatchObject({lightColorTheme:"ocean",darkColorTheme:"rose"});
});

test.each(["", "ko-KR"])("a legacy caption target '%s' retains its state and survives disabling translation", target => {
  store.preferences.save(store.preferences.read());
  store.close();
  const db = new Database(join(root, databaseName));
  db.run("UPDATE preferences SET value=?", [JSON.stringify({live:false, translateTo:target, subtitleSegments:4})]);
  db.close();
  store = new Store(root);
  const saved = store.preferences.read();
  expect(saved).toMatchObject({live:false, translateCaptions:!!target, translateTo:target || "en-US", subtitleSegments:4});
  store.preferences.save({...saved, translateCaptions:false, translateTo:"ko-KR"});
  expect(store.preferences.recording()).toMatchObject({live:false, translateCaptions:false, translateTo:"ko-KR"});
  expect(() => store.preferences.save({...saved, translateTo:""})).toThrow("字幕");
});

test("diverging caption translation edits never enable a different window's target", () => {
  const base = store.preferences.read();
  const merged = mergePreferences({base,value:{...base,translateCaptions:true},conflicts:[]},{...base,translateTo:"fr-FR"});
  expect(merged.conflicts).toEqual(["translateCaptions","translateTo"]);
  expect(resolvePreferences(merged,true).value).toMatchObject({translateCaptions:true,translateTo:"en-US"});
  expect(resolvePreferences(merged,false).value).toMatchObject({translateCaptions:false,translateTo:"fr-FR"});
});

test("older preferences keep their values and secondary windows receive appearance only", () => {
  store.preferences.save({...store.preferences.read(), language:"English"});
  store.close();
  const db = new Database(join(root, databaseName));
  db.run("UPDATE preferences SET value=?", [JSON.stringify({language:"English", profile:"private",googleCalendar:"team"})]);
  db.close();
  store = new Store(root);
  const previous = store.preferences.read();
  expect(previous.calendarSelection).toEqual({mac:null,google:["team"]});
  expect(previous.language).toBe("English");
  expect(previous.chatThinking).toBe("");
  expect(previous.meetingLinkDefault).toBe("system");
  expect(previous.meetingLinkZoom).toBe("inherit");
  expect(previous.notificationPresentation).toBe("systemNotification");
  expect(previous).toMatchObject({screenshotFormat:"webp",screenshotQuality:80});
  expect(()=>store.preferences.save({...previous,notificationPresentation:"invalid"} as unknown as typeof previous)).toThrow("通知方法");
  for (const change of [{screenshotFormat:"gif"}, {screenshotFormat:"toString"}, {screenshotQuality:85}, {screenshotQuality:0}]) {
    expect(() => store.preferences.save({...previous, ...change} as typeof previous)).toThrow("スクリーンショット");
  }
  expect(appearanceOf(previous)).toEqual(defaultAppearance);
  for (const change of [{appLanguage:"de"}, {theme:"auto"}, {lightColorTheme:"chat"}, {darkColorTheme:"constructor"},
    {textSize:11}, {textSize:19}, {textSize:13.5}, {mainWidth:"constructor"}, {chatWidth:""}, {sidebarStyle:"tiny"}]) {
    expect(() => store.preferences.save({...previous, ...change} as typeof previous)).toThrow("外観");
  }
  expect(store.preferences.read()).toEqual(previous);
});

function fixture(checkVolume?:ReturnType<typeof storageLocations>["check"]) {
  const calls: string[] = [];
  const access = {drive:true, calendar:true, connection:"first"};
  const api = preferenceRequests({
    preferences: store.preferences,checkVolume,
    meetingApplications: async () => [{id:"test.browser",name:"Browser"},{id:"us.zoom.xos",name:"Zoom",service:"zoom"}],
    chooseProfile: async () => undefined,
    confirmShorterRetention: async () => { calls.push("confirm"); return false; },
    googleStatus: async () => { calls.push("google"); return access; },
    runtime: {
      get connectionId() {return access.connection;},
      version: "fixture",
      models: async (refresh,_,piOnly) => {
        calls.push(piOnly ? "pi" : refresh ? "refresh" : "models");
        return [{provider:"fixture", model:"text",levels:["low","high"]}, {provider:"fixture", model:"image", vision:true}];
      },
      credential: async () => {
        calls.push("credential");
        access.connection="new";
        store.preferences.checkImageConnection(access.connection);
      },
    },
    providerChanged:()=>{calls.push("provider");},
    didSave: (_, next) => {
      expect(store.preferences.read()).toEqual(next);
      calls.push("saved");
    },
  });
  return {api, calls, access};
}

test("model visibility persists independently and retired runtime switches cannot be written",async()=>{
  const {api,calls,access}=fixture();
  const before={...store.preferences.read(),backupLocation:"drive" as const};
  store.preferences.save({...before,enablePi:false} as typeof before);
  access.drive=false;
  for (const key of ["enableCodex","enableClaude","enablePi","calendar"]) {
    await expect(api.setProviderPreference({key:key as "modelVisibility",previous:{},value:{}})).rejects.toThrow("設定値");
  }
  const modelVisibility={"fixture/text":false};
  await api.setProviderPreference({key:"modelVisibility",previous:{},value:modelVisibility});
  await expect(api.setProviderPreference({key:"modelVisibility",previous:{},value:{}})).rejects.toThrow("設定が変更");
  expect(calls).toEqual(["provider"]);
  expect(store.preferences.read()).toEqual({...before,modelVisibility});
});

test("changing a storage registration invalidates pending choices and resets only that destination",async()=>{
  const host="fixture.cloud.databricks.com";
  const key=`volume:${host}:${crypto.randomUUID()}` as const;
  const volume={key,namespace:"demo.notes",owner:"fixture@example.com",userId:"123"};
  const events:string[]=[];
  const registration=Promise.withResolvers<void>();
  const locations=storageLocations({preferences:store.preferences,accounts:async()=>[{host,volume}],
    cancelBackup:()=>events.push("cancel"),changed:()=>events.push("changed"),cancelSignIn:()=>events.push("stop"),
    change:async()=>{await registration.promise;},signOut:async()=>{events.push("logout");}});
  const {api}=fixture(locations.check);
  const initial=store.preferences.read();
  await expect(api.configure({preferences:{...initial,backupLocation:`volume:${host}:${crypto.randomUUID()}`}})).rejects.toThrow("保存場所");
  await api.configure({preferences:{...initial,backupLocation:key}});
  await locations.signOut("another.cloud.databricks.com");
  expect(store.preferences.read().backupLocation).toBe(key);
  const validate=await locations.check(key);
  const changing=locations.requests.changeVolume({host,previous:key,namespace:"demo.new"});
  await expect(locations.signOut(host)).rejects.toThrow("進行中");
  expect(validate).toThrow("変更");
  registration.resolve();
  await changing;
  expect(validate).toThrow("変更");
  expect(store.preferences.read().backupLocation).toBe("mac");
  expect(events).toEqual(["cancel","logout","cancel","changed"]);
  await api.configure({preferences:{...initial,backupLocation:"drive"}});
  await locations.signOut(host);
  expect(store.preferences.read().backupLocation).toBe("drive");
});

test("visibility projects across windows and reloads without rewriting saved destinations or secrets",async()=>{
  const {api,calls} = fixture();
  const previous = {...store.preferences.read(),provider:"fixture",model:"text",imageProvider:"fixture",imageModel:"image"};
  store.preferences.save(previous);
  const preferences = {...previous,modelVisibility:{"fixture/text":false,"fixture/image":false}};
  await api.configure({preferences,baseline:previous});
  expect(calls).toEqual(["saved"]);
  expect((await api.models({refresh:true})).map(item=>item.hidden)).toEqual([true,true]);
  expect(calls).toEqual(["saved","refresh"]);
  await api.models({piOnly:true});
  expect(calls.at(-1)).toBe("pi");
  await expect(api.configure({preferences:previous,baseline:previous})).rejects.toThrow("設定が変更");
  const draft=mergePreferences({base:previous,value:preferences,conflicts:[]},{...previous,modelVisibility:{"fixture/text":false}});
  expect(draft.conflicts).toEqual(["modelVisibility"]);
  store.close();
  store = new Store(root);
  expect(store.preferences.read()).toEqual(preferences);
});

test("meeting links check installed choices only for new targets and keep unavailable saved choices", async () => {
  const {api} = fixture();
  const current = store.preferences.read();
  for (const change of [{meetingLinkDefault:"inherit"},{meetingLinkZoom:"application:/tmp/a.app"},
    {meetingLinkTeams:"application:us.zoom.xos"},{meetingLinkDefault:"application:us.zoom.xos"},{meetingLinkZoom:"application:unknown"}]) {
    await expect(api.configure({preferences:{...current,...change}})).rejects.toThrow("アプリ");
    expect(store.preferences.read()).toEqual(current);
  }
  const chosen = {...current,meetingLinkDefault:"application:test.browser",meetingLinkZoom:"application:us.zoom.xos"};
  await api.configure({preferences:chosen});
  expect(store.preferences.read()).toEqual(chosen);
  const missing = {...chosen,meetingLinkZoom:"application:former.app"};
  store.preferences.save(missing);
  await api.configure({preferences:{...missing,textSize:16}});
  expect(store.preferences.read().meetingLinkZoom).toBe("application:former.app");
  await api.configure({preferences:{...missing,meetingLinkZoom:"inherit"}});
  expect(store.preferences.read().meetingLinkZoom).toBe("inherit");
});

test("each save validates all requested services once, unrelated saves skip them", async () => {
  const {api, calls} = fixture();
  const preferences = {...store.preferences.read(), provider:"fixture", model:"text", autoSummary:true,
    imageProvider:"fixture", imageModel:"image", summaryProvider:"fixture", summaryModel:"text",
    calendar:true, calendarSource:"google", backupLocation:"drive"} as const;
  await api.configure({preferences, key:"test"});
  expect(calls).toEqual(["google", "models", "credential", "saved"]);
  calls.length = 0;
  await api.configure({preferences:{...preferences, calendar:false, backupLocation:"mac"}});
  expect(calls).toEqual(["saved"]);
});

test("cancelled or invalid changes never notify consumers or update credentials", async () => {
  const {api, calls, access} = fixture();
  const previous = store.preferences.read();
  const preferences = {...previous, backupLocation:"drive"} as const;
  await expect(api.configure({preferences:{...preferences, retentionDays:1}})).rejects.toThrow("取り消し");
  access.calendar = false;
  await expect(api.configure({preferences:{...preferences, calendar:true, calendarSource:"google"}})).rejects.toThrow("Google カレンダー");
  await expect(api.configure({preferences:{...preferences, imageProvider:"fixture", imageModel:"text"}, key:"test"})).rejects.toThrow("画像に対応");
  expect(store.preferences.read()).toEqual(previous);
  expect(calls).toEqual(["confirm", "google", "google", "models"]);
});

test("a pending model check cannot overwrite a newer settings change", async () => {
  const {api, calls} = fixture();
  const preferences = store.preferences.read();
  const saving = api.configure({preferences:{...preferences, provider:"fixture", model:"text"}, key:"test"});
  store.preferences.save({...preferences, profile:"新しいプロフィール"});
  await expect(saving).rejects.toThrow("設定が変更");
  expect(store.preferences.read().profile).toBe("新しいプロフィール");
  expect(calls).toEqual(["models"]);
});

test("a stale form is rejected before prompting, writing credentials or updating saved values", async () => {
  const {api,calls} = fixture();
  const baseline = store.preferences.read();
  const incoming = {...baseline,theme:"dark"} as const;
  store.preferences.save(incoming);
  await expect(api.configure({baseline,preferences:{...baseline,retentionDays:1},key:"test"})).rejects.toThrow("設定が変更");
  expect(store.preferences.read()).toEqual(incoming);
  expect(calls).toEqual([]);
});

test("live preferences merge independent edits, preserve unresolved conflicts and accept either choice", async () => {
  const {api} = fixture();
  const base = store.preferences.read();
  const draft = {...mergePreferences(undefined,base),value:{...base,textSize:17,profile:"Draft"}};
  const incoming = {...base,theme:"dark",textSize:15} as const;
  const merged = mergePreferences(draft,incoming);
  expect(merged.value).toMatchObject({theme:"dark",textSize:17,profile:"Draft"});
  expect(merged.conflicts).toEqual(["textSize"]);
  const newer = {...incoming,language:"English"};
  const refreshed = mergePreferences(merged,newer);
  expect(refreshed.conflicts).toEqual(["textSize"]);
  expect(resolvePreferences(refreshed,false)).toEqual({base:newer,value:{...newer,profile:"Draft"},conflicts:[]});
  const keep = resolvePreferences(refreshed,true);
  expect(keep.conflicts).toEqual([]);
  store.preferences.save(newer);
  await api.configure({baseline:keep.base,preferences:keep.value});
  expect(store.preferences.read()).toEqual({...newer,textSize:17,profile:"Draft"});
  expect(mergePreferences(merged,{...incoming,textSize:17}).conflicts).toEqual([]);
});

test("old clients cannot enable screenshot uploads for capture or summary",async()=>{
  const {api,calls}=fixture();
  const base={...store.preferences.read(),imageProvider:"fixture",imageModel:"image"};
  for (const field of ["analyzeCaptures","summaryImages"]) {
    await expect(api.configure({preferences:{...base,[field]:true}})).rejects.toThrow("文字認識");
  }
  expect(store.preferences.read()).toMatchObject({summaryImages:false,analyzeCaptures:false});
  expect(calls).toEqual([]);
});

test("a sharing choice cannot silently transfer to a different image model", () => {
  const base = {...store.preferences.read(),imageProvider:"first",imageModel:"vision"};
  const draft = {...mergePreferences(undefined,base),value:{...base,liveCanvas:true,summaryImages:true}};
  const incoming = {...base,imageProvider:"other",theme:"dark"} as const;
  const merged = mergePreferences(draft,incoming);
  expect(merged.conflicts).toContain("liveCanvas");
  expect(resolvePreferences(merged,false).value).toEqual(incoming);
  expect(resolvePreferences(merged,true).value).toEqual({...draft.value,theme:"dark"});
});

test("chat effort is validated for the chosen model and never carries over to another provider",async()=>{
  const {api}=fixture();
  const base=store.preferences.read();
  const preferences={...base,provider:"fixture",model:"text",chatThinking:"high",summaryProvider:"fixture",summaryModel:"text",summaryThinking:"low"} as const;
  await expect(api.configure({preferences:{...base,chatThinking:"high"}})).rejects.toThrow("推論強度");
  await api.configure({preferences});
  await expect(api.configure({preferences:{...preferences,chatThinking:"medium"}})).rejects.toThrow("推論強度");
  await expect(api.configure({preferences:{...preferences,model:"image",summaryThinking:""}})).rejects.toThrow("推論強度");
  store.close();
  store=new Store(root);
  expect(store.preferences.read()).toEqual(preferences);
  const draft=updateDraft(preferences,{chatThinking:"low"});
  expect(draft.summaryThinking).toBe("low");
  const other=updateDraft(preferences,{provider:"other"});
  expect(other.chatThinking).toBe("");
  const merged=mergePreferences({base:preferences,value:draft,conflicts:[]},other);
  expect(merged.conflicts).toContain("chatThinking");
  expect(resolvePreferences(merged,false).value).toEqual(other);
  expect(resolvePreferences(merged,true).value).toEqual(draft);
  await fixture().api.configure({preferences:{...preferences,chatThinking:""}});
  expect(store.preferences.read().chatThinking).toBe("");
});

test("drafts reset only the changed model's settings and consents and resolve model groups together",()=>{
  const base = {...store.preferences.read(),provider:"fixture",model:"text",summaryProvider:"fixture",summaryModel:"text",summaryThinking:"high",autoSummary:true,
    summaryFallbackProvider:"fixture",summaryFallbackModel:"other",imageProvider:"fixture",imageModel:"vision",
    imageFallbackProvider:"fixture",imageFallbackModel:"second",summaryImages:true,liveCanvas:true} as const;
  const kept = {summaryModel:"text",summaryThinking:"high",summaryFallbackModel:"other",autoSummary:true};
  expect(updateDraft(base,{model:"",provider:""})).toMatchObject(kept);
  expect(updateDraft(base,{model:"other"})).toMatchObject(kept);
  expect(updateDraft(base,{summaryModel:"other"})).toMatchObject({summaryThinking:"",summaryFallbackModel:"",autoSummary:true});
  expect(updateDraft(base,{summaryProvider:"",summaryModel:""})).toMatchObject({summaryThinking:"",summaryFallbackModel:"",autoSummary:false});
  expect(updateDraft(base,{imageFallbackModel:"third"})).toMatchObject({summaryImages:false,liveCanvas:true});
  expect(updateDraft(base,{imageModel:"another"})).toMatchObject({summaryImages:false,liveCanvas:false,imageFallbackModel:""});
  const draft = {...mergePreferences(undefined,base),value:updateDraft(base,{summaryThinking:"low"})};
  const incoming = updateDraft(base,{summaryModel:"other",theme:"dark"});
  const merged = mergePreferences(draft,incoming);
  expect(merged.conflicts).toContain("summaryThinking");
  expect(resolvePreferences(merged,true).value).toEqual({...draft.value,theme:"dark"});
  expect(resolvePreferences(merged,false).value).toEqual(incoming);
});
test.each([true,false])("previous call notification choice survives the new master switch: %s",notifyCall=>{
  store.preferences.save(store.preferences.read());
  store.close();
  const db = new Database(join(root,databaseName));
  db.run("UPDATE preferences SET value=?",[JSON.stringify({notifyCall,calendar:true,reminders:!notifyCall})]);
  db.close();
  store = new Store(root);
  expect(store.preferences.read()).toMatchObject({meetingDetection:true,notifyCall,reminders:!notifyCall});
  store.preferences.save({...store.preferences.read(),meetingDetection:false});
  store.close();
  store = new Store(root);
  expect(store.preferences.read()).toMatchObject({meetingDetection:false,notifyCall,reminders:!notifyCall});
});

test("resuming alerts cannot silently merge a new notification source from another window",()=>{
  const base = {...store.preferences.read(),meetingDetection:false};
  const draft = {...mergePreferences(undefined,base),value:{...base,meetingDetection:true}};
  const incoming = {...base,notifyCall:true};
  const merged = mergePreferences(draft,incoming);
  expect(merged.conflicts).toContain("notifyCall");
  expect(resolvePreferences(merged,true).value).toEqual(draft.value);
  expect(resolvePreferences(merged,false).value).toEqual(incoming);
});

test("meeting notification style applies to calls and events but does not enable either source", () => {
  store.preferences.save({...store.preferences.read(),notificationPresentation:"prominentPopup"});
  store.close();
  store = new Store(root);
  expect(store.preferences.read()).toMatchObject({notificationPresentation:"prominentPopup",reminders:false,notifyCall:false});
  expect(store.preferences.recording()).not.toHaveProperty("notificationPresentation");
});

test.each([{languageDetection:"all"}, {languageDetection:"off"}, {languageDetection:["ko-KR","ja-JP"]}])(
  "old detection settings survive a reopen and keep unrelated preferences: %j", ({languageDetection}) => {
  store.preferences.save(store.preferences.read());
  store.close();
  const db = new Database(join(root,databaseName));
  db.run("UPDATE preferences SET value=?",[JSON.stringify({languageDetection,locale:"de-DE",profile:"existing"})]);
  db.close();
  store = new Store(root);
  const saved = store.preferences.read();
  expect(saved).toMatchObject({locale:"de-DE",profile:"existing",recognition:{automatic:languageDetection!=="off",
    scope:typeof languageDetection==="string" ? "all" : "selected",
    selected:typeof languageDetection==="string" ? ["ja-JP","en-US"] : languageDetection}});
  expect(store.preferences.recording().languageDetection).toEqual(typeof languageDetection==="string" ? languageDetection : [...languageDetection]);
  store.preferences.save({...saved,recognition:{...saved.recognition,automatic:false}});
  expect(store.preferences.recording().languageDetection).toBe("off");
  expect(store.preferences.read().recognition.selected).toEqual(saved.recognition.selected);
  expect(store.preferences.read()).not.toHaveProperty("languageDetection");
});

test("recording settings are isolated from unrelated preferences and later changes", () => {
  const original = store.preferences.read();
  store.preferences.save({...original, recognition:{automatic:true,scope:"selected",selected:["ja-JP","en-US"]}, profile: "unrelated"});
  const snapshot = store.preferences.recording();
  store.preferences.save({...original, live: !snapshot.live});
  expect(snapshot.languageDetection).toEqual(["ja-JP", "en-US"]);
  expect(snapshot.live).toBe(original.live);
  expect(snapshot).not.toHaveProperty("profile");
  expect(snapshot).not.toHaveProperty("googleCalendar");
  expect(snapshot).not.toHaveProperty("calendarSelection");
  expect(snapshot).not.toHaveProperty("searchWeights");
});

test("Drive consent changes independently of invalid settings and stale drafts cannot reinstate it",async()=>{
  const {api}=fixture();
  const email="demo@example.invalid";
  await api.setSummaryDrive({previous:"",email});
  const enabled=store.preferences.read();
  const revision=store.preferences.summaryDriveRevision;
  const initial=autosave({status:{kind:"idle"}},{type:"received",preferences:enabled});
  const draft=autosave(initial,{type:"edit",change:value=>({...value,summaryPrompt:""})});
  expect(autosave(draft,{type:"send"}).status.kind).toBe("pending");
  const saved=await api.setSummaryDrive({previous:email,email:""});
  const applied=autosave(draft,{type:"applied",change:value=>({...value,summaryDriveEmail:saved})});
  expect(applied.draft!.value).toMatchObject({summaryDriveEmail:"",summaryPrompt:""});
  expect(store.preferences.read()).toMatchObject({summaryDriveEmail:"",summaryPrompt:enabled.summaryPrompt});
  expect(store.preferences.summaryDriveRevision).toBeGreaterThan(revision);
  await expect(api.configure({preferences:enabled})).rejects.toThrow("設定が変更");
  await expect(api.setSummaryDrive({email,previous:email})).rejects.toThrow("設定が変更");
  expect(store.preferences.read().summaryDriveEmail).toBe("");
});

test("shared intake validates Pi and effort together, independently of chat, and clears on disconnect",async()=>{
  const {api,calls}=fixture();
  const before=store.preferences.read();
  const preferences=updateDraft(before,{intakeProvider:"fixture",intakeModel:"text",intakeThinking:"low"});
  await api.configure({preferences});
  expect(calls).toContain("pi");
  expect(store.preferences.agentModels().intake).toEqual({provider:"fixture",model:"text",thinking:"low"});
  await expect(api.configure({preferences:{...preferences,intakeThinking:"max"}})).rejects.toThrow("推論強度");
  await expect(api.configure({preferences:{...preferences,intakeProvider:"Claude"}})).rejects.toThrow("Pi");
  expect(store.preferences.read()).toEqual(preferences);
  const clear=disconnectModels(preferences,"fixture","text");
  expect(clear).toEqual(before);
  await api.configure({preferences:clear});
  expect(store.preferences.agentModels().intake).toBeNull();
});

test.each([true,false])("legacy intake choices migrate only once and only when unanimous (same=%s)",same=>{
  const agent=store.assistant.saveAgent({...initial,paused:false});
  const connection={host:"fixture.cloud.databricks.com",service:"system.ai.gmail",registration:"first"};
  const id=store.tasks.intake.save({agent,connection,rule:initialRule(connection.service),enabled:false},0);
  const choice={provider:"fixture",model:"text",thinking:"low"} as const;
  store.preferences.save({...store.preferences.read(),profile:"kept"});
  store.close();
  const db=new Database(join(root,databaseName));
  db.run("UPDATE preferences SET value=json_remove(value,'$.intakeProvider','$.intakeModel','$.intakeThinking')");
  db.run("UPDATE intake_sources SET destination=?,enabled=1 WHERE id=?",[JSON.stringify(choice),id]);
  db.run("INSERT INTO agent_models VALUES (?,'intake','fixture','text',?)",[agent,same ? "low" : "high"]);
  db.run("UPDATE agents SET language='English' WHERE id=?",[agent]);
  db.close();
  store=new Store(root);
  expect(store.assistant.agent(agent)).not.toHaveProperty("language");
  expect(store.assistant.agent(agent).memory).toBe(initial.memory);
  expect(store.preferences.read().profile).toBe("kept");
  expect(store.preferences.agentModels(agent).intake).toEqual(same ? choice : null);
  expect(store.tasks.intake.get(agent,id)).not.toHaveProperty("destination");
  if (same) store.preferences.save({...store.preferences.read(),intakeProvider:"",intakeModel:"",intakeThinking:""});
  expect(store.tasks.intake.begin(1000)).toBeUndefined();
  store.tasks.intake.change({agent,id,revision:1,action:"delete"},1001);
  store.close();
  store=new Store(root);
  expect(store.preferences.agentModels(agent).intake).toBeNull();
});
