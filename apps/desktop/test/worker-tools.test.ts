import { exportPlan } from "../src/storage/agent-package/export";
import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { emptyMemory } from "../src/contract/assistant";
import { availableMeetingTools, chatToolPolicy, allMeetingTools, meetingSearchNames, toggleWorkerTool, workerMeetingTools, workerToolLock } from "../src/contract/agent-tools";
import type { Completion } from "../src/contract/provider";
import { Automation } from "../src/main/automation";
import { searchTools } from "../src/main/meeting-tools";
import { databaseName } from "../src/storage/store";
import { automaticModel, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const initial = {id:"", name:"Worker", soul:"", skills:[], memory:emptyMemory, dreaming:false,
  paused:false, revision:0};

test("agent toggles only change exact denials, never inherited, wildcard or suspended access",()=>{
  const policy = {allowed:["query_*","get_meetings"],denied:["*projects"],workers:{denied:["get_meetings"]}};
  const denied = ["mcp__gmail__*","mcp__dahlia__query_meetings","query_meetings"];
  expect(workerMeetingTools(policy,denied)).toEqual([]);
  expect(workerMeetingTools(undefined,null)).toEqual([]);
  expect(workerMeetingTools({...policy,allowed:[]})).toEqual([]);
  const enabled = toggleWorkerTool(policy,denied,"query_meetings");
  expect(enabled).toEqual(["mcp__gmail__*"]);
  expect(workerMeetingTools(policy,enabled)).toEqual(["query_meetings"]);
  expect(toggleWorkerTool(policy,enabled,"query_meetings")).toEqual([...enabled,"query_meetings"]);
  const agent={bundle:{tools:policy,skills:[]},workerDenied:denied};
  expect(availableMeetingTools(chatToolPolicy(agent))).toEqual(["get_meetings"]);
  expect(availableMeetingTools(chatToolPolicy(agent,true))).toEqual([]);
  expect(availableMeetingTools(chatToolPolicy({workerDenied:null}))).toEqual([]);
  expect(toggleWorkerTool(policy,denied,"get_meetings")).toEqual([...denied,"get_meetings"]);
  for (const name of ["query_projects","get_meeting_transcript"] as const) {
    expect(workerToolLock(policy,denied,name)).toBe("package");
    expect(toggleWorkerTool(policy,denied,name)).toBe(denied);
  }
  for (const pattern of ["*","query_*","mcp__dahlia__*_meetings",allMeetingTools]) {
    const mixed = [...denied,pattern];
    expect(workerToolLock(policy,mixed,"query_meetings")).toBe(pattern===allMeetingTools ? "paused" : "pattern");
    expect(toggleWorkerTool(policy,mixed,"query_meetings")).toBe(mixed);
  }
});

test("a task cannot gain access between reviewing its scope and enqueueing it",()=>{
  using fixture = new LibraryFixture();
  const {assistant,tasks} = fixture.store;
  configureModel(fixture.store);
  const agent = assistant.saveAgent({...initial,workerDenied:["get_*"]});
  const reviewed=workerMeetingTools(undefined,assistant.agent(agent).workerDenied);
  assistant.saveAgent({...assistant.agent(agent),workerDenied:[]});
  tasks.assign({agent,prompt:"Find",meetingTools:reviewed});
  expect(JSON.parse(tasks.inbox(agent).tasks[0]!.searchGrant!)).toEqual(["query_meetings","query_projects"]);
  assistant.saveAgent({...assistant.agent(agent),workerDenied:["query_projects"]});
  for (const meetingTools of [reviewed,[],["query_meetings","query_meetings"],["other"],true,null]) {
    expect(()=>tasks.assign({agent,prompt:"Find",meetingTools:meetingTools as typeof reviewed})).toThrow();
  }
  expect(tasks.inbox(agent).tasks).toHaveLength(1);
});

test("an opted-in task only receives the intersection of queued and current tools; follow-ups have none", async () => {
  using fixture = new LibraryFixture();
  const {assistant, tasks} = fixture.store;
  configureModel(fixture.store);
  const agent = assistant.saveAgent({...initial, workerDenied:["get_*"]});
  const id = tasks.assign({agent, prompt:"Find", meetingTools:["query_meetings","query_projects"]});
  assistant.saveAgent({...assistant.agent(agent), workerDenied:["mcp__dahlia__query_projects"]});
  const store = fixture.store;
  const inputs:Completion[] = [];
  const service = new Automation(store, {complete:async input => {
    inputs.push(input);
    if (input.tools) {
      expect(await input.tools.execute("query_meetings", {})).toContain("朝会");
      for (const name of ["get_meetings", "query_projects", "update_meeting_summary"]) {
        expect(() => input.tools!.execute(name, {})).toThrow();
      }
    }
    return "Report";
  }}, () => "idle", () => {}, () => {});
  await service.tick();
  expect(searchTools.map(tool => tool.name)).toEqual([...meetingSearchNames]);
  expect(inputs[0]?.external).toBeUndefined();
  const tools = inputs[0]!.tools!;
  expect(tools.definitions.map(tool => tool.name)).toEqual(["query_meetings"]);
  expect(() => tools.execute("query_meetings", {})).toThrow();
  const task = store.tasks.inbox(agent).tasks[0]!;
  expect(task.searchGrant).toBeNull();
  store.tasks.reply({id, agent, revision:task.revision, action:"followUp", prompt:"More"});
  await service.tick();
  expect(inputs).toHaveLength(2);
  expect(inputs[1]?.tools).toBeUndefined();
});

test("revocation before launch fails closed, retries and scheduled tasks cannot inherit permission", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  configureModel(store);
  const {assistant, tasks} = store;
  const agent = assistant.saveAgent({...initial,...automaticModel});
  const id = tasks.assign({agent, prompt:"Search", meetingTools:meetingSearchNames});
  assistant.saveAgent({...assistant.agent(agent), workerDenied:[allMeetingTools]});
  expect(() => tasks.assign({agent, prompt:"Search", meetingTools:meetingSearchNames})).toThrow();
  expect(() => assistant.saveAgent({...assistant.agent(agent), workerDenied:["invalid pattern"]})).toThrow();
  const inputs:Completion[] = [];
  const service = new Automation(store, {complete:async input => { inputs.push(input); return "Report"; }}, () => "idle", () => {}, () => {});
  await service.tick();
  expect(inputs).toHaveLength(0);
  expect(tasks.inbox(agent).tasks[0]?.status).toBe("failed");
  assistant.saveAgent({...assistant.agent(agent), workerDenied:[]});
  tasks.changeTask({agent, id, action:"retry",expected:tasks.models.manual()});
  await service.tick();
  const schedule = tasks.schedule({agent, trigger:"interval", minutes:60, prompt:"Regular"});
  tasks.changeSchedule({agent, id:schedule, action:"run"});
  await service.tick();
  expect(inputs).toHaveLength(2);
  expect(inputs[0]?.tools).toBeUndefined();
  expect(inputs[1]?.tools?.definitions.map(tool=>tool.name)).toEqual(["dahlia_guide"]);
});

test("a corrupt local policy cannot launch work or prevent repairing the agent", async () => {
  using fixture = new LibraryFixture();
  configureModel(fixture.store);
  const agent = fixture.store.assistant.saveAgent(initial);
  const id=fixture.store.tasks.assign({agent, prompt:"Search", meetingTools:meetingSearchNames});
  fixture.store.close();
  const db = new Database(join(fixture.root, databaseName));
  db.run("UPDATE agents SET workerDenied='broken' WHERE id=?", [agent]);
  db.close();
  const store = fixture.reopen();
  expect(store.assistant.agent(agent).workerDenied).toBeNull();
  let called = false;
  const service=new Automation(store, {complete:async () => { called = true; return "No"; }}, () => "idle", () => {}, () => {});
  await service.tick();
  store.tasks.changeTask({agent,id,action:"retry",expected:store.tasks.models.manual()});
  await service.tick();
  expect(called).toBe(false);
  expect(store.tasks.inbox(agent).tasks[0]).toMatchObject({status:"failed",error:expect.stringContaining("禁止設定")});
  store.assistant.saveAgent({...store.assistant.agent(agent), workerDenied:["*"]});
  expect(store.assistant.agent(agent).workerDenied).toEqual(["*"]);
});

test("export preserves local blocks for direct chats and workers",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const id=assistant.saveAgent({...initial,workerDenied:["get_meeting_transcript"]});
  const {tools}=exportPlan(assistant,id).finish(new Map()).definition;
  expect(tools.denied).toContain("get_meeting_transcript");
  expect(workerMeetingTools(tools)).not.toContain("get_meeting_transcript");
});
