import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { developmentProfile, resetDevelopmentData } from "../dev";
import { Store } from "../src/storage/store";
import { dataFolder, withDataDirectory } from "../src/storage/directory";
import { createMeeting, temporaryDirectories } from "./fixtures/meetings";
import { initial } from "./fixtures/agent-conversation";

const temporaryDirectory = temporaryDirectories();

test.each([false,true])("v91 keeps the daily review only for the same authorized Agent destination (global enabled: %s)",enabled=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const create=(name:string)=>store.assistant.saveAgent({...initial,name,paused:false,memory:initial.memory+"- Keep this",
    unattended:{expected:null,choice:{provider:"fixture",model:name}}});
  const same=create("same"),other=create("other");
  store.preferences.save(store.preferences.read());
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec(`ALTER TABLE agents DROP COLUMN dreamTime; PRAGMA user_version=91;
    UPDATE preferences SET value=json_set(value,'$.memoryReview',json('${enabled}'),
      '$.dreamProvider','fixture','$.dreamModel','same','$.dreamThinking','medium')`);
  db.close();
  const reopened=new Store(root);
  try {
    expect(reopened.assistant.agent(same)).toMatchObject({dreaming:enabled,dreamTime:"04:00",memory:initial.memory+"- Keep this"});
    expect(reopened.assistant.agent(other)).toMatchObject({dreaming:false,memory:initial.memory+"- Keep this"});
    for (const key of ["memoryReview","dreamModel","dreamProvider","dreamThinking"]) expect(reopened.preferences.read()).not.toHaveProperty(key);
  } finally {reopened.close();}
});

test("v88 fallback allocation preserves a later agent's populated folder",()=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const first=store.assistant.saveAgent({...initial,name:"A / B"});
  const name="agent-"+first;
  const owner=store.assistant.saveAgent({...initial,name});
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("UPDATE agent_skill_folders SET name=(SELECT name FROM agents WHERE id=agent); PRAGMA user_version=88");
  db.close();
  const path=join(root,"Dahlia","agents",name,"skills","local");
  mkdirSync(path,{recursive:true});
  writeFileSync(join(path,"SKILL.md"),"---\nname: local\ndescription: private\n---\nowner only");
  const reopened=new Store(root);
  try {
    const {assistant}=reopened;
    expect(assistant.skillInstructions(assistant.agent(owner))).toContain("owner only");
    expect(assistant.skillInstructions(assistant.agent(first))).not.toContain("owner only");
  } finally { reopened.close(); }
});

test("v88 repairs invalid and aliased skill reservations in original allocation order",()=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const ids=["Café","Cafe\u0301","R / D"].map(name=>store.assistant.saveAgent({...initial,name}));
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("UPDATE agent_skill_folders SET name=(SELECT name FROM agents WHERE id=agent); PRAGMA user_version=88");
  db.close();
  const reopened=new Store(root);
  try {
    expect(ids.map(id=>reopened.assistant.agentSkills(id).folder)).toEqual(["Café","agent-"+ids[1],"agent-"+ids[2]]);
  } finally { reopened.close(); }
});

test("v87 binds existing agents to their current skills folders",()=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const id=store.assistant.saveAgent({...initial,name:"Before"});
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("DROP TABLE agent_skill_folders; PRAGMA user_version=87");
  db.close();
  const reopened=new Store(root);
  try {
    const {assistant}=reopened;
    assistant.saveAgent({...assistant.agent(id),name:"After"});
    expect(assistant.agentSkills(id).folder).toBe("Before");
  } finally { reopened.close(); }
});

test("v86 preserves worker conversations and ownership",()=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const id=store.assistant.saveAgent({...initial,paused:false});
  store.tasks.assign({agent:id,prompt:"Before upgrade"});
  store.tasks.finish(store.tasks.claim()!,{body:"Original"});
  const target={scope:"agent",id} as const;
  const thread=store.assistant.threads(target)[0]!.id;
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("ALTER TABLE agents DROP COLUMN workerApproval; PRAGMA user_version=86");
  db.close();
  const reopened=new Store(root);
  try {
    const {assistant}=reopened;
    expect(assistant.agent(id)).not.toHaveProperty("workerApproval");
    expect(assistant.isWorker(id,thread)).toBe(true);
    expect(assistant.conversations(target,thread).messages.at(-1)?.body).toBe("Original");
    const other=assistant.saveAgent({...initial,name:"New"});
    expect(assistant.isWorker(other,thread)).toBe(false);
  } finally {reopened.close();}
});

test("v85 recognizes reserved introductions but does not infer an automatic title from matching text alone",()=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const reserved=store.assistant.saveAgent({...initial,name:"Pending"},{provider:"fixture",model:"mock",connection:"test"});
  const asked=store.assistant.saveAgent(initial);
  store.assistant.append({id:asked,scope:"agent"},undefined,"user",initial.name,1);
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("ALTER TABLE threads DROP COLUMN agent_title; PRAGMA user_version=85");
  db.close();
  const reopened=new Store(root);
  try {
    const {assistant}=reopened;
    assistant.saveAgent({...assistant.agent(asked),name:"Other"});
    assistant.saveAgent({...assistant.agent(reserved),name:"Renamed"});
    expect(assistant.threads({id:reserved,scope:"agent"})[0]?.title).toBe("Renamed");
    expect(assistant.threads({id:asked,scope:"agent"})[0]?.title).toBe(initial.name);
  } finally {reopened.close();}
});

test("v84 preserves existing Agents and conversations without scheduling introductions",()=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const id=store.assistant.saveAgent(initial);
  const target={id,scope:"agent"} as const;
  const thread=store.assistant.append(target,undefined,"user","Existing message");
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("DROP TABLE agent_greetings; PRAGMA user_version=84");
  db.close();
  const reopened=new Store(root);
  expect(reopened.assistant.turns.greeting()).toBeNull();
  expect(reopened.assistant.turns.currentThread(id)).toBe(thread);
  expect(reopened.assistant.conversations(target,thread).messages).toMatchObject([{body:"Existing message"}]);
  reopened.close();
});

test("v80 keeps the original summary and its history without rewriting Markdown", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = createMeeting(store, "記録");
  const key = {id, kind:"summary"} as const;
  const first = store.documents.save({...key, base:null, body:"初版"});
  const latest = store.documents.save({...key, base:first.current, body:"## 経過\r\n\r\n次版\r\n"});
  store.close();
  const db = new Database(join(root, "dahlia-electrobun.sqlite"));
  db.exec("DROP TABLE summary_documents; DROP TABLE meeting_labels; PRAGMA user_version=80");
  db.close();
  const reopened = new Store(root);
  try {
    expect(reopened.library.metadata(id).labels).toBeUndefined();
    expect(reopened.summaryDocuments.read(id).structured_summary?.title).toBe("記録");
    expect(reopened.documents.read(key)).toEqual(latest);
    expect(reopened.documents.read({...key, revision:first.current!}).body).toBe("初版");
  } finally { reopened.close(); }
});

test("v79 keeps existing Agent memory opt-ins and starts without any revocations",()=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const settings=store.preferences.read();
  const id=store.assistant.saveAgent(initial);
  store.preferences.save(settings);
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec(`DROP TABLE memory_access; PRAGMA user_version=79;
    UPDATE preferences SET value=json_remove(value,'$.agentMemory','$.memoryReview')`);
  db.close();
  const reopened=new Store(root);
  try {
    expect(reopened.preferences.read()).toEqual(settings);
    expect(reopened.assistant.agent(id)).toMatchObject({dreaming:true,memory:initial.memory,revision:1});
    expect(reopened.preferences.memoryRevision()).toBeUndefined();
    expect(reopened.preferences.read()).not.toHaveProperty("memoryReview");
  } finally { reopened.close(); }
});

test("v74 ranking preferences survive addition of local benchmark samples", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const original = store.preferences.read();
  const settings = {...original, customRanking: true, searchWeights: {...original.searchWeights, note: 7}};
  store.preferences.save(settings);
  store.close();
  const db = new Database(join(root, "dahlia-electrobun.sqlite"));
  db.exec("DROP TABLE ranking_samples; PRAGMA user_version=74");
  db.close();
  const reopened = new Store(root);
  try {
    expect(reopened.preferences.read()).toEqual(settings);
    expect(reopened.searchBenchmark.info()).toBeNull();
  } finally { reopened.close(); }
});

test("v73 summaries remain readable without a saved export location",()=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const key={id:createMeeting(store,"会議"),kind:"summary"} as const;
  const page=store.documents.save({...key,base:null,body:"既存の要約"});
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("DROP TABLE summary_exports; PRAGMA user_version=73");
  db.close();
  const reopened=new Store(root);
  try {
    expect(reopened.documents.read(key)).toEqual(page);
    expect(reopened.summaryExports.destination({id:key.id,current:page.current!})).toBeNull();
  } finally { reopened.close(); }
});

test("v44 summaries retain the stored model and editable revision without inventing a request",()=>{
  const root=temporaryDirectory();
  const store=new Store(root);
  const key={id:createMeeting(store,"会議"),kind:"summary"} as const;
  const original=store.documents.save({...key,base:null,body:"保存した要約"},"old",{
    provider:"fixture",model:"old",detail:"standard",language:"ja",thinking:"low",revisions:[],
  });
  store.close();
  const db=new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("DROP TABLE summary_requests; ALTER TABLE documents DROP COLUMN change_token; PRAGMA user_version=44");
  db.close();
  const reopened=new Store(root);
  try {
    const page=reopened.documents.read(key);
    expect(page).toEqual(original);
    expect(page.source).not.toHaveProperty("requested");
    expect(page.source).not.toHaveProperty("images");
    expect(reopened.documents.save({...key,base:original.current,body:"追記"}).history).toHaveLength(2);
  } finally { reopened.close(); }
});

test("v41 summaries retain their model without inventing a reasoning level",()=>{
  const root = temporaryDirectory();
  const store = new Store(root);
  const key = {id:createMeeting(store,"会議"),kind:"summary"} as const;
  const source = {provider:"fixture",model:"old",detail:"brief",language:"日本語",revisions:[]} as const;
  store.documents.save({...key,body:"以前の要約",base:null},"old",{...source,revisions:[]});
  store.close();
  const db = new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("DROP TABLE summary_efforts; PRAGMA user_version=41");
  db.close();
  const reopened = new Store(root);
  expect(reopened.documents.read(key)).toMatchObject({body:"以前の要約",source});
  expect(reopened.documents.read(key).source).not.toHaveProperty("thinking");
  reopened.close();
});

test("legacy transcripts and interrupted recordings remain accessible", () => {
  const root = temporaryDirectory();
  const db = new Database(join(root, "dahlia-electrobun.sqlite"));
  db.exec("CREATE TABLE meetings(id TEXT PRIMARY KEY,title TEXT,created INTEGER,transcript TEXT); INSERT INTO meetings VALUES('old','A',1,'保存済み')");
  db.close();
  mkdirSync(join(root, "old"));
  writeFileSync(join(root, "old", "mic.caf"), "legacy");
  const store = new Store(root);
  const {recording} = store.beginRecording("old");
  writeFileSync(join(root, recording, "system.caf"), "partial");
  store.close();
  const reopened = new Store(root);
  const [legacy, interrupted] = reopened.details().recordings;
  expect(legacy?.audioProblem).toContain("録音開始時刻");
  expect(legacy?.missingTrack).toBe("Mac");
  expect(interrupted?.missingTrack).toBe("マイク");
  expect(() => reopened.recordings.audioDirectory("old",legacy!.id)).toThrow("録音開始時刻");
  expect(reopened.lines("old", legacy!.revisions[0]!.id).lines[0]?.text).toBe("保存済み");
  expect(interrupted).toMatchObject({id:recording, audio:true, interrupted:true, revisions:[]});
  reopened.close();
});

test("v1 migration retains both legacy texts, screenshots and audio segments across reopens", () => {
  const root = temporaryDirectory();
  const path = join(root,"dahlia-electrobun.sqlite");
  const old = new Database(path);
  old.exec(`
    PRAGMA user_version=1;
    CREATE TABLE meetings(id TEXT PRIMARY KEY,title TEXT,created INTEGER,transcript TEXT);
    CREATE TABLE recordings(id TEXT PRIMARY KEY,meeting TEXT REFERENCES meetings(id),created INTEGER,transcript TEXT);
    CREATE TABLE screenshots(id TEXT PRIMARY KEY,meeting TEXT REFERENCES meetings(id),created INTEGER,jpeg BLOB);
    CREATE INDEX recordings_by_meeting ON recordings(meeting,created);
    INSERT INTO meetings VALUES ('a','A',1,'初版');
    INSERT INTO recordings VALUES ('a','a',1,'再生成');
    INSERT INTO screenshots VALUES ('s','a',2,x'ff');
  `);
  old.close();
  mkdirSync(join(root, "a"));
  for (const [stem, time] of [["mic", "7.5"],["mic-1","307.5"],["system","8.0"]]) {
    writeFileSync(join(root,"a",stem+".caf"), "data");
    writeFileSync(join(root,"a",stem+".start"), time!);
  }
  const store = new Store(root);
  const {recordings,shots} = store.details("a");
  expect(shots[0]).toMatchObject({id:"s",created:2,recording:null,offsetMs:null});
  expect(recordings[0]!.revisions.map(r => store.lines("a",r.id).lines[0]?.text)).toEqual(["再生成","初版"]);
  const other = createMeeting(store, "B");
  expect(store.lines(other,recordings[0]!.revisions[0]!.id).lines).toEqual([]);
  store.recordings.saveTranscript("a", [{source:"mic",startMs:3,endMs:200,text:"最新"}]);
  store.close();
  const opened = new Store(root);
  expect(opened.details("a").recordings[0]!.revisions.map(r=>opened.lines("a",r.id).lines[0]?.text))
    .toEqual(["最新","再生成","初版"]);
  opened.close();
  const db = new Database(path, {readonly:true});
  expect(db.query("PRAGMA foreign_key_check").all()).toEqual([]);
  expect(db.query("SELECT count(DISTINCT workspace) n FROM meetings").get()).toEqual({n:1});
  expect(db.query("SELECT start_ms FROM audio_segments ORDER BY start_ms").all())
    .toEqual([{start_ms:0},{start_ms:500},{start_ms:300000}]);
  db.close();
});

const profile = developmentProfile("/worktree/a/apps/desktop");

test("dev reset refuses a busy database, archives the entire data directory and starts empty", () => {
  const home = temporaryDirectory();
  const root = join(home, dataFolder(profile));
  expect(resetDevelopmentData(home, profile)).toBeUndefined();
  const store = new Store(root);
  const id = createMeeting(store, "keep");
  const {recording:rec} = store.beginRecording(id);
  writeFileSync(join(root,rec,"mic.caf"),"original");
  expect(() => resetDevelopmentData(home, profile)).toThrow("Close Dahlia Bun");
  store.close();
  const backup = resetDevelopmentData(home, profile)!;
  const fresh = new Store(root);
  expect(fresh.library.search({}).items).toEqual([]);
  fresh.close();
  const archived = new Store(backup);
  expect(archived.details().meeting?.id).toBe(id);
  expect(archived.details().recordings[0]?.audio).toBeTrue();
  archived.close();
});

test("failed migration rolls back without replacing the source tables", () => {
  const path = temporaryDirectory();
  const file = join(path, "dahlia-electrobun.sqlite");
  const db = new Database(file);
  db.exec(`CREATE TABLE meetings(id TEXT PRIMARY KEY,title TEXT,created INTEGER,transcript TEXT);
    INSERT INTO meetings VALUES('bad',NULL,1,'keep'); PRAGMA user_version=1;`);
  db.close();
  expect(() => new Store(path)).toThrow();
  const old = new Database(file,{readonly:true});
  expect(old.query("PRAGMA user_version").get()).toEqual({user_version:1});
  expect(old.query("SELECT transcript FROM meetings").get()).toEqual({transcript:"keep"});
  old.close();
});

test("v2 meetings gain an empty note without a reset", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = createMeeting(store,"既存会議");
  store.close();
  const db = new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("ALTER TABLE meetings DROP COLUMN note; PRAGMA user_version=2;");
  db.close();
  const upgraded = new Store(root);
  expect(upgraded.details(id).meeting).toMatchObject({id,title:"既存会議",note:""});
  upgraded.close();
});

test("startup and reset exclude each other before the meeting database opens", () => {
  const home = temporaryDirectory();
  withDataDirectory(home, () => {
    expect(() => resetDevelopmentData(home, profile)).toThrow();
    expect(() => withDataDirectory(home, () => {}, profile)).toThrow();
  }, profile);
  expect(resetDevelopmentData(home, profile)).toBeUndefined();
});

test("worktrees open independent stores and reset only their own data", () => {
  const home = temporaryDirectory();
  const other = developmentProfile("/worktree/b/apps/desktop");
  const open = (id?: string) => withDataDirectory(home, root => new Store(root,undefined,home), id);
  const original = open();
  const first = open(profile);
  try {
    const second = open(other);
    try {
      expect(second.workspace).not.toBe(first.workspace);
      const agents=[original,first,second].map(({assistant})=>{
        const id=assistant.saveAgent(initial);
        const path=assistant.skillFolder(id);
        expect(assistant.agentSkills(id).path).toBe(path);
        return {assistant,id,path};
      });
      expect(agents[0].path).toBe(join(home,"Dahlia","agents",initial.name,"skills"));
      const local=join(agents[1].path,"local");
      mkdirSync(local);
      writeFileSync(join(local,"SKILL.md"),"---\nname: local\ndescription: private\n---\nprofile only");
      expect(agents.map(({assistant,id})=>assistant.agentSkills(id).items.length)).toEqual([0,1,0]);
      expect(() => resetDevelopmentData(home, other)).toThrow("Close Dahlia Bun");
    } finally {
      second.close();
    }
    expect(resetDevelopmentData(home, other)).toBeString();
    expect(() => resetDevelopmentData(home, profile)).toThrow("Close Dahlia Bun");
  } finally {
    first.close();
    original.close();
  }
  const reopened = open(developmentProfile("/worktree/a/apps/desktop"));
  try {
    expect(reopened.workspace).toBe(first.workspace);
  } finally {
    reopened.close();
  }
});

test("v90 leaves model choices empty and keeps explicit choices", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const chat = {provider:"chat-host",model:"chat"};
  const explicit = {provider:"own-host",model:"own",thinking:"low"} as const;
  const empty = store.assistant.saveAgent({...initial,name:"Empty"});
  const chosen = store.assistant.saveAgent({...initial,name:"Chosen",unattended:{expected:null,choice:explicit}});
  const intakeOnly = store.assistant.saveAgent({...initial,name:"Intake",intake:{expected:null,choice:explicit}});
  store.preferences.save({...store.preferences.read(),...chat,autoSummary:true,chatThinking:"high",reviewProvider:"own-host",reviewModel:"review"});
  store.close();
  const db = new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec(`UPDATE preferences SET value=json_set(value,'$.summaryThinking','high',
    '$.summaryFallbackProvider','backup','$.summaryFallbackModel','other'); PRAGMA user_version=90`);
  db.close();
  const reopened = new Store(root);
  try {
    const {preferences} = reopened;
    expect(preferences.read()).toMatchObject({...chat,chatThinking:"high",autoSummary:false,summaryProvider:"",summaryModel:"",summaryThinking:"",summaryFallbackModel:"",summaryFallbackProvider:"",
      reviewProvider:"own-host",reviewModel:"review"});
    expect(preferences.agentModels(empty)).toMatchObject({unattended:null,intake:null});
    expect(preferences.agentModels(chosen)).toMatchObject({unattended:explicit,intake:null});
    expect(preferences.agentModels(intakeOnly)).toMatchObject({unattended:null,intake:explicit});
    preferences.save({...preferences.read(),provider:"later-host",model:"later"});
  } finally { reopened.close(); }
  const again = new Store(root);
  try {
    expect(again.preferences.read()).toMatchObject({provider:"later-host",summaryModel:"",reviewModel:"review"});
    expect(again.preferences.agentModels(empty).unattended).toBeNull();
  } finally { again.close(); }
});

test("v90 leaves AI review unselected when the chat default cannot review", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const codex = {provider:"Codex",model:"gpt"};
  const id = store.assistant.saveAgent(initial);
  store.preferences.save({...store.preferences.read(),...codex});
  store.close();
  const db = new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("PRAGMA user_version=90");
  db.close();
  const reopened = new Store(root);
  try {
    expect(reopened.preferences.read()).toMatchObject({summaryModel:"",reviewProvider:"",reviewModel:""});
    expect(reopened.preferences.agentModels(id).unattended).toBeNull();
  } finally { reopened.close(); }
});

test("v90 leaves model choices empty when there is no chat default", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = store.assistant.saveAgent(initial);
  store.close();
  const db = new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("PRAGMA user_version=90");
  db.close();
  const reopened = new Store(root);
  try {
    expect(reopened.preferences.read()).toMatchObject({summaryModel:"",reviewModel:""});
    expect(reopened.preferences.agentModels(id).unattended).toBeNull();
  } finally { reopened.close(); }
});

test("v89 moves assignments into meetings and keeps unassigned meetings without a join table", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = createMeeting(store,"Assigned");
  const other = createMeeting(store,"Unassigned");
  const project = store.library.project({name:"Lab",instructions:""});
  store.close();
  const db = new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec(`DROP TRIGGER recent_project_INSERT;
    DROP TRIGGER recent_project_UPDATE;
    DROP TRIGGER revision_meeting_project;
    DROP INDEX meetings_project;
    ALTER TABLE meetings DROP COLUMN project_id;
    CREATE TABLE meeting_projects(meeting TEXT,project TEXT,PRIMARY KEY(meeting,project));
    PRAGMA user_version=89;`);
  db.run("INSERT INTO meeting_projects VALUES (?,?)",[id,project]);
  db.close();
  const reopened = new Store(root);
  try {
    expect(reopened.library.recents().meetings.map(row => row.id)).toEqual([other,id]);
    expect(reopened.library.metadata(id).projectId).toBe(project);
    reopened.edit({id,title:"Edited",note:""});
    expect(reopened.library.recents().meetings[0]?.id).toBe(id);
    expect(reopened.library.metadata(other).projectId).toBeNull();
    reopened.library.removeProject(project);
    expect(reopened.library.metadata(id).projectId).toBeNull();
  } finally { reopened.close(); }
  const migrated = new Database(join(root,"dahlia-electrobun.sqlite"),{readonly:true});
  try {
    expect(migrated.query("SELECT 1 FROM sqlite_schema WHERE name='meeting_projects'").get()).toBeNull();
    expect(migrated.query("PRAGMA foreign_key_check").all()).toEqual([]);
  } finally { migrated.close(); }
});
