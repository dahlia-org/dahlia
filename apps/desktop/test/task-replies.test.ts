import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { emptyMemory } from "../src/contract/assistant";
import { Automation } from "../src/main/automation";
import { taskResult } from "../src/main/task-result";
import { databaseName } from "../src/storage/store";
import { configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const initial = {id:"", name:"係", soul:"", skills:[], memory:emptyMemory, dreaming:true, paused:false, revision:0, language:"日本語"};

test("only complete, short requests for a decision are actionable", () => {
  expect(taskResult('```json\n{"kind":"question","body":"When?"}\n```')).toEqual({kind:"question",body:"When?"});
  for (const text of ['report', 'null', '{"kind":"suggestion"}', '{"kind":"accept","body":"yes"}', '{"kind":"suggestion","body":" "}']) {
    expect(taskResult(text)).toEqual({kind:"report", body:text});
  }
  expect(taskResult(JSON.stringify({kind:"suggestion",body:"語".repeat(501)})).kind).toBe("report");
  expect(() => taskResult(" \n ")).toThrow();
});

test("questions and suggestions require a matching decision and keep a single thread across restarts", async () => {
  using fixture = new LibraryFixture();
  let {store} = fixture;
  configureModel(store);
  const agent = store.assistant.saveAgent(initial);
  const other = store.assistant.saveAgent({...initial, name:"別"});
  const target = {id:agent, scope:"agent" as const};
  const responses = [{kind:"question",body:"期限は？"},{kind:"suggestion",body:"明日の予定を作りますか？"},{kind:"report",body:"下書き"}];
  const inputs: string[] = [];
  const service = () => new Automation(store, {complete: async input => {
    inputs.push(input.prompt);
    expect(input.external).toBeUndefined();
    expect(input.tools).toBeUndefined();
    return JSON.stringify(responses.shift());
  }}, () => "idle", () => {}, () => {});
  const id = store.tasks.assign({agent,prompt:"期限を決める"});
  await service().tick();
  const latest = () => store.tasks.inbox(agent,"unread").tasks[0]!;
  const {revision,thread} = latest();
  expect(latest()).toMatchObject({preview:"期限は？",notice:"question"});
  const answer = {id,agent,revision,action:"answer" as const,prompt:"明日"};
  expect(() => store.tasks.changeTask({id,agent,action:"seen"})).toThrow();
  expect(() => store.tasks.reply({...answer,agent:other})).toThrow();
  expect(() => store.tasks.reply({...answer,prompt:" \t"})).toThrow();
  expect(() => store.tasks.reply({...answer,action:"accept"})).toThrow();
  expect(() => store.tasks.reply({...answer,action:"followUp"})).toThrow();
  store.assistant.append(target,thread!,"user","別の手動メッセージ");
  await service().requests().replyTask(answer);
  expect(() => store.tasks.reply(answer)).toThrow();
  expect(() => store.assistant.update({...target,thread:thread!,archived:true})).toThrow();
  expect(() => store.assistant.append(target,thread!,"user","競合")).toThrow();
  expect(store.tasks.counts().total).toBe(0);
  store = fixture.reopen();
  await service().tick();
  expect(inputs).toHaveLength(1);
  expect(latest()).toMatchObject({thread,status:"failed",error:expect.stringContaining("送信先")});
  await service().requests().changeTask({id,agent,revision:latest().revision,action:"retry",expected:latest().retryDestination});
  await service().tick();
  expect(JSON.parse(inputs[1]!)).toEqual({request:"明日",history:[{role:"user",body:"期限を決める"},{role:"assistant",body:"期限は？"}]});
  expect(latest()).toMatchObject({thread,notice:"suggestion",preview:"明日の予定を作りますか？"});
  expect(() => store.tasks.reply({...answer,action:"dismiss"})).toThrow();
  store.tasks.reply({id,agent,revision:latest().revision,action:"accept"});
  await service().tick();
  expect(inputs[2]).not.toContain("別の手動");
  expect(latest()).toMatchObject({thread,notice:"report",preview:"下書き"});
  const history = store.assistant.conversations(target,thread!);
  expect(history.threads).toHaveLength(1);
  expect(history.messages).toHaveLength(7);
  expect(store.assistant.memoryReview(Date.now()+1)).toBeUndefined();
});

test("dismissal is local, and a late reply cannot replace a retried follow-up", () => {
  using fixture = new LibraryFixture();
  const {assistant,tasks} = fixture.store;
  const agent = assistant.saveAgent(initial);
  const id = tasks.assign({agent,prompt:"Check"});
  const first = tasks.claim()!;
  tasks.finish(first,{kind:"suggestion",body:"Draft?"});
  assistant.saveAgent({...assistant.agent(agent),paused:true});
  expect(() => tasks.reply({agent,id,revision:first.revision,action:"accept"})).toThrow();
  tasks.reply({agent,id,revision:first.revision,action:"dismiss"});
  expect(tasks.counts().total).toBe(0);
  expect(tasks.claim()).toBeNull();
  const {revision,thread} = tasks.inbox(agent).tasks[0]!;
  assistant.saveAgent({...assistant.agent(agent),paused:false});
  const input = {agent,id,revision,action:"followUp" as const,prompt:"More"};
  const target = {id:agent,scope:"agent" as const,thread:thread!};
  assistant.update({...target,archived:true});
  expect(() => tasks.reply(input)).toThrow("復元");
  assistant.update({...target,archived:false});
  tasks.reply(input);
  const pending = tasks.claim()!;
  tasks.changeTask({agent,id,action:"cancel"});
  assistant.update({...target,archived:true});
  expect(() => tasks.changeTask({agent,id,action:"retry"})).toThrow("復元");
  assistant.update({...target,archived:false});
  assistant.saveAgent({...assistant.agent(agent),paused:true});
  expect(() => tasks.changeTask({agent,id,action:"retry"})).toThrow("停止中");
  assistant.saveAgent({...assistant.agent(agent),paused:false});
  expect(() => tasks.changeTask({agent,id,action:"retry",expected:tasks.models.manual()})).toThrow("手動タスクのモデル");
  configureModel(fixture.store);
  tasks.changeTask({agent,id,action:"retry",expected:tasks.models.manual()});
  const fresh = tasks.claim()!;
  tasks.finish(pending,{body:"Too late"});
  tasks.finish(fresh,{body:"Success"});
  expect(assistant.conversations(target,thread!).messages.map(item => item.body)).toEqual(["Check","Draft?","More","Success"]);
});

test("v24 migration links only the original worker pair, not subsequent private chat", () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent(initial);
  const id = store.tasks.assign({agent,prompt:"Request"});
  store.tasks.finish(store.tasks.claim()!,{body:"Result"});
  const {thread} = store.tasks.inbox(agent).tasks[0]!;
  store.assistant.append({id:agent,scope:"agent"}, thread!, "user", "Private");
  store.close();
  const old = new Database(join(fixture.root,databaseName));
  old.exec(`DROP INDEX task_messages; DROP INDEX tasks_by_thread; ALTER TABLE messages DROP COLUMN task;
    ALTER TABLE tasks DROP COLUMN notice; ALTER TABLE tasks DROP COLUMN revision; PRAGMA user_version=24`);
  old.close();
  const {tasks} = fixture.reopen();
  expect(tasks.inbox(agent).tasks[0]).toMatchObject({id,thread,preview:"Result",notice:"report"});
  tasks.reply({agent,id,revision:0,action:"followUp",prompt:"Again"});
  expect(tasks.history(tasks.claim()!)?.map(item => item.body)).toEqual(["Request","Result"]);
});
