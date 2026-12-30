import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { writeFileSync, mkdirSync } from "node:fs";
import { join } from "node:path";
import { developmentProfile, resetDevelopmentData } from "../dev";
import { databaseName, Store } from "../src/storage/store";
import { migrate, PrototypeDatabaseError } from "../src/storage/schema";
import { dataFolder, withDataDirectory } from "../src/storage/directory";
import { createMeeting, temporaryDirectories } from "./fixtures/meetings";
import { Automation } from "../src/main/automation";
import type { Completion } from "../src/contract/provider";
import { LibraryFixture } from "./fixtures/library";
import { automaticModel } from "./fixtures/assistant";
import { initial } from "./fixtures/agent-conversation";

const temporaryDirectory = temporaryDirectories();

const profile = developmentProfile("/worktree/a/apps/desktop");

test("initialization is atomic and reopening preserves the workspace and search revision", () => {
  using db = new Database(":memory:");
  db.exec("PRAGMA foreign_keys=ON; PRAGMA max_page_count=10");
  expect(() => migrate(db)).toThrow();
  expect(db.query("SELECT name FROM sqlite_schema").all()).toEqual([]);
  expect(db.query("PRAGMA user_version").get()).toEqual({user_version:0});
  expect(db.query("PRAGMA application_id").get()).toEqual({application_id:0});
  db.exec("PRAGMA max_page_count=10000");
  migrate(db);
  expect(db.query("PRAGMA user_version").get()).toEqual({user_version:7});
  expect(db.query("PRAGMA integrity_check").get()).toEqual({integrity_check:"ok"});
  expect(db.query("PRAGMA foreign_key_check").all()).toEqual([]);
  const workspaces = db.query("SELECT id,personal FROM workspaces");
  const initial = workspaces.all();
  expect(initial).toEqual([{id:expect.any(String),personal:1}]);
  db.exec("UPDATE search_revision SET value=5");
  migrate(db);
  expect(workspaces.all()).toEqual(initial);
  expect(db.query("SELECT value FROM search_revision").get()).toEqual({value:5});
});

test("the initial schema enforces strict storage classes", () => {
  using db = new Database(":memory:");
  migrate(db);
  expect(db.query("SELECT name FROM pragma_table_list WHERE schema='main' AND type='table' AND name NOT LIKE 'sqlite_%' AND strict=0").all()).toEqual([]);
  expect(() => db.run("INSERT INTO meetings(id,workspace,title,created) SELECT 'm',id,'title','bad' FROM workspaces")).toThrow();
});

test("an earlier development database stays untouched", () => {
  using db = new Database(":memory:");
  db.exec("PRAGMA application_id=0x44484c41; PRAGMA user_version=1; CREATE TABLE meetings(title TEXT); INSERT INTO meetings VALUES ('keep')");
  expect(() => migrate(db)).toThrow(PrototypeDatabaseError);
  expect(db.query("SELECT title FROM meetings").get()).toEqual({title:"keep"});
  expect(db.query("PRAGMA user_version").get()).toEqual({user_version:1});
});

test.each([0,1,2,94])("prototype database v%i is left intact", version => {
  using db = new Database(":memory:");
  db.exec(`CREATE TABLE meetings(title TEXT); INSERT INTO meetings VALUES('keep'); PRAGMA user_version=${version}`);
  expect(() => migrate(db)).toThrow(PrototypeDatabaseError);
  expect(db.query("PRAGMA user_version").get()).toEqual({user_version:version});
  expect(db.query("SELECT * FROM meetings").all()).toEqual([{title:"keep"}]);
});

test.each([undefined, profile])("legacy profile %s rejects startup without modifying its data", selected => {
  const home = temporaryDirectory();
  const root = join(home, dataFolder(selected));
  mkdirSync(root, {recursive:true});
  const path = join(root, databaseName);
  {
    using db = new Database(path);
    db.exec("CREATE TABLE meetings(title TEXT); INSERT INTO meetings VALUES('keep'); PRAGMA user_version=94");
  }
  const open = () => new Store(root,undefined,home);
  expect(open).toThrow(PrototypeDatabaseError);
  using db = new Database(path,{readonly:true});
  expect(db.query("SELECT title FROM meetings").get()).toEqual({title:"keep"});
});

test("a newer Dahlia database requires an app update", () => {
  using db = new Database(":memory:");
  migrate(db);
  db.exec("PRAGMA user_version=8");
  expect(() => migrate(db)).not.toThrow(PrototypeDatabaseError);
  expect(() => migrate(db)).toThrow("新しいバージョン");
  expect(db.query("PRAGMA user_version").get()).toEqual({user_version:8});
});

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

const removeHomeScope=`ALTER TABLE tasks DROP COLUMN homeContext;
  ALTER TABLE schedules DROP COLUMN homeContext;
  ALTER TABLE agent_reminders DROP COLUMN homeContext;`;

for (const version of [2,6]) test(`v${version} queued, timed and reminder runs do not acquire Home context on upgrade`,async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent({...initial,...automaticModel,paused:false,dreaming:false,memory:initial.memory+"\nPrivate memory"});
  const target={scope:"agent",id:agent} as const;
  const home=assistant.append(target,undefined,"user","Private message");
  const timer={agent,trigger:"interval",minutes:15,prompt:"Old timer"} as const;
  const id=tasks.schedule(timer,0);
  tasks.changeSchedule({agent,id,action:"run"});
  tasks.reminders.save({agent,at:900001,note:"Old reminder"},0);
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  db.exec(removeHomeScope);
  if (version===2) db.exec(`DROP TRIGGER resume_calendar_watches; DROP TABLE calendar_watches; DROP TABLE personal_schedules;
    DROP TABLE schedule_results; ALTER TABLE schedules DROP COLUMN automation; ALTER TABLE task_schedules DROP COLUMN automation;
    DELETE FROM agent_events;`);
  db.exec(`PRAGMA user_version=${version}`);
  db.close();
  const store=fixture.reopen();
  const sent:Completion[]=[];
  const runner=new Automation(store,{complete:async request=>{sent.push(request);return "Result";}},()=>"idle",()=>{},()=>{});
  await runner.tick(1);
  await runner.tick(900000);
  await runner.tick(900001);
  store.tasks.schedule({...timer,id,name:"Renamed"});
  await runner.tick(1800000);
  expect(sent.map(call=>JSON.parse(call.prompt).request)).toEqual(["Old timer","Old timer","Old reminder","Old timer"]);
  for (const request of sent) {
    expect(request.piSession).toBeUndefined();
    expect(request.system+request.prompt).not.toMatch(/Private memory|Private message/);
    expect(request.tools).toBeUndefined();
  }
  expect(store.assistant.chatContext(target,home).history).toHaveLength(1);
  const fresh=store.tasks.schedule({...timer,prompt:"New timer"},1800000);
  store.tasks.changeSchedule({agent,id:fresh,action:"run"});
  await runner.tick(1800001);
  expect(sent[4]?.piSession).toMatchObject({id:home,history:[{body:"Private message"}]});
  expect(sent[4]?.system).toContain("Private memory");
});

test("the first rolling review after v6 migration keeps summary and checklist access without Bot memory",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const now=new Date(2026,11,21,9).getTime();
  const agent=store.assistant.saveAgent({...initial,...automaticModel,paused:false,dreaming:false,memory:initial.memory+"\nPrivate memory"});
  store.assistant.append({scope:"agent",id:agent},undefined,"user","Private chat");
  const home=store.assistant.home(agent);
  home.saveReview({...home.review(),body:"- [ ] Existing item"});
  const id=crypto.randomUUID();
  store.materialize({id,title:"Recent meeting",created:now-1000,note:""});
  store.documents.save({id,kind:"summary",base:null,body:"Recent summary"});
  const draft={agent,trigger:"rollingReview",minutes:540,prompt:"Review items"} as const;
  const old=store.tasks.schedule(draft,now-1);
  store.close();
  const db=new Database(join(fixture.root,databaseName));
  db.exec(removeHomeScope+"PRAGMA user_version=6");
  db.close();
  const migrated=fixture.reopen();
  const sent:Completion[]=[];
  const runner=new Automation(migrated,{complete:async request=>{
    sent.push(request);
    return JSON.stringify({changes:[],report:null});
  }},()=>"idle",()=>{},()=>{});
  await runner.tick(now);
  expect(sent).toHaveLength(1);
  expect(JSON.parse(sent[0]!.prompt)).toMatchObject({list:"- [ ] Existing item",meetings:[{id,summary:"Recent summary"}]});
  expect(sent[0]!.piSession).toBeUndefined();
  expect(sent[0]!.system+sent[0]!.prompt).not.toMatch(/Private memory|Private chat/);
  migrated.tasks.changeSchedule({agent,id:old,action:"pause"});
  migrated.tasks.schedule(draft,now);
  await runner.tick(now+86400000);
  expect(sent[1]?.system).toContain("Private memory");
});

test("v2 schedules and active work keep their original sharing defaults on upgrade",()=>{
  using db=new Database(":memory:");
  migrate(db);
  db.exec(`${removeHomeScope} DROP TRIGGER resume_calendar_watches; DROP TABLE calendar_watches; DROP TABLE personal_schedules; DROP TABLE schedule_results;
    ALTER TABLE schedules DROP COLUMN automation;
    ALTER TABLE task_schedules DROP COLUMN automation;
    PRAGMA user_version=2;
    INSERT INTO schedules(id,agent,trigger,minutes,prompt) VALUES('s','agent','daily',90,'keep');
    INSERT INTO tasks(id,agent,prompt,created,runMode) VALUES('t','agent','old',1,'automatic'),('m','agent','manual',2,'manual');
    INSERT INTO task_schedules(task,schedule) VALUES('t','s');`);
  migrate(db);
  expect(db.query("SELECT * FROM agent_events").all()).toEqual([{id:"t",agent:"agent",kind:"run",received:1}]);
  expect(db.query("SELECT prompt,automation FROM schedules").get()).toEqual({prompt:"keep",automation:null});
  expect(db.query("SELECT * FROM task_schedules").get()).toEqual({task:"t",schedule:"s",automation:null});
  expect(db.query("PRAGMA user_version").get()).toEqual({user_version:7});
});

test("v3 databases gain personal schedules and keep older intake receipts",()=>{
  using db=new Database(":memory:");
  migrate(db);
  db.exec(`${removeHomeScope} DROP TRIGGER resume_calendar_watches; DROP TABLE calendar_watches; DROP TABLE personal_schedules;
    INSERT INTO intake_items(source,itemKey,task,occurred) VALUES('source','abc','task',50);
    PRAGMA user_version=3;`);
  migrate(db);
  expect(db.query("SELECT itemKey,occurred FROM intake_items").get()).toEqual({itemKey:"abc",occurred:50});
  expect(db.query("SELECT * FROM personal_schedules").all()).toEqual([]);
});

test("v4 calendar receipts survive migration and remain distinct from later event triggers",()=>{
  using db=new Database(":memory:");
  migrate(db);
  db.exec(`${removeHomeScope} DROP TRIGGER resume_calendar_watches;
    DROP TABLE calendar_watches;
    DROP TABLE task_events;
    CREATE TABLE task_events(task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
      schedule TEXT NOT NULL,event TEXT NOT NULL,start INTEGER NOT NULL,series TEXT NOT NULL,
      UNIQUE(schedule,event,start)) STRICT;
    INSERT INTO task_events VALUES('task','schedule','event',100,'series');
    PRAGMA user_version=4;`);
  migrate(db);
  expect(db.query("SELECT * FROM task_events").get()).toEqual({task:"task",schedule:"schedule",event:"event",start:100,series:"series",phase:"",watchSince:null});
  expect(db.query("PRAGMA user_version").get()).toEqual({user_version:7});
});

test("v5 end receipts keep the last known activation boundary through later watch resets",()=>{
  using db=new Database(":memory:");
  migrate(db);
  db.exec(`${removeHomeScope} ALTER TABLE task_events DROP COLUMN watchSince;
    INSERT INTO calendar_watches(schedule,since) VALUES('s',100);
    INSERT INTO task_events VALUES('task','s','event',50,'series','end:mac');
    PRAGMA user_version=5;`);
  migrate(db);
  db.exec("UPDATE calendar_watches SET since=300");
  expect(db.query("SELECT watchSince FROM task_events").get()).toEqual({watchSince:100});
});
