import { expect, test } from "bun:test";
import { emptyMemory } from "../src/contract/assistant";
import { Automation } from "../src/main/automation";
import { affectsConversation, affectedMeeting } from "../src/ui/workspace-changes";
import { LibraryFixture } from "./fixtures/library";
import { configureModel } from "./fixtures/assistant";

const blank = {id:"", soul:"", skills:[], memory:emptyMemory, remember:false, dreaming:false, paused:false, revision:0, language:"日本語"};

test("all-agent inbox pages retain equal timestamps, read state and ownership across new arrivals", () => {
  using fixture = new LibraryFixture();
  const {assistant, tasks} = fixture.store;
  const first = assistant.saveAgent({...blank, name:"First"});
  const second = assistant.saveAgent({...blank, name:"Second"});
  const ids = Array.from({length: 52}, (_, index) => tasks.assign({agent: index % 2 ? first : second, prompt: `Task ${index}`}, 42));
  expect(tasks.counts().total).toBe(0);
  expect(tasks.inbox(undefined, "active").tasks.length).toBe(50);
  for (const id of ids) {
    const task = tasks.claim()!;
    expect(task.id).toBe(id);
    tasks.finish(task, {body:"Done"});
  }
  const page = tasks.inbox(undefined, "unread");
  expect(tasks.counts()).toEqual({total:52, byAgent:{[first]:26, [second]:26}});
  expect(page.tasks.map(task => task.id)).toEqual(ids.slice(2).reverse());
  expect(page.next).toBe(ids[2]!);
  const target = {id:page.next!, agent:second};
  expect(() => tasks.changeTask({...target, agent:first, action:"seen"})).toThrow();
  tasks.changeTask({...target, action:"seen"});
  tasks.assign({agent:first, prompt:"New"}, 43);
  const older = tasks.inbox(undefined, "unread", page.next);
  expect(older.tasks.map(task => task.id)).toEqual(ids.slice(0,2).reverse());
  expect(older.next).toBeUndefined();
  expect(tasks.counts().byAgent[second]).toBe(25);
  tasks.changeTask({...target, action:"unread"});
  expect(fixture.reopen().tasks.counts().total).toBe(52);
});

test("schedule edits keep the current due time, disabled state, queued prompt and agent boundary", () => {
  using fixture = new LibraryFixture();
  const {assistant, tasks} = fixture.store;
  const agent = assistant.saveAgent({...blank, name:"First"});
  const other = assistant.saveAgent({...blank, name:"Second", paused:true});
  const original = {agent, prompt:"First prompt", trigger:"interval" as const, minutes:30};
  const id = tasks.schedule(original, 0);
  tasks.changeSchedule({agent, id, action:"run"});
  tasks.schedule({...original, id, name:"Weekly tasks"});
  expect(tasks.inbox(agent).tasks[0]?.status).toBe("pending");
  expect(() => tasks.schedule({...original,id,name:"a".repeat(81)})).toThrow();
  expect(() => tasks.schedule({...original,id,name:"not\na name"})).toThrow();
  tasks.changeSchedule({agent, id, action:"pause"});
  const edit = {...original, id, prompt:"New prompt"};
  expect(tasks.schedule(edit, 1000)).toBe(id);
  expect(tasks.inbox(agent).schedules).toEqual([{...edit, name:"Weekly tasks", due:1_800_000, enabled:false}]);
  expect(tasks.inbox(agent).tasks[0]?.prompt).toBe(original.prompt);
  expect(() => tasks.schedule({...edit, agent:other})).toThrow();
  expect(() => tasks.schedule({...edit, minutes:1})).toThrow();
  expect(() => tasks.assign({agent:other, prompt:"No"})).toThrow();
  expect(() => tasks.assign({agent, prompt:"   "})).toThrow();
  tasks.schedule({...edit, trigger:"finished", minutes:0});
  expect(tasks.inbox(agent).schedules[0]).toMatchObject({due:null, enabled:false});
  expect(() => tasks.changeSchedule({agent, id, action:"run"})).toThrow();
});

test("a direct assignment publishes task changes, then makes its result available only to the right chat", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  configureModel(store);
  const agent = store.assistant.saveAgent({...blank, name:"First"});
  const changes: string[] = [];
  const service = new Automation(store, {complete:async () => "Report"}, () => "idle", () => {}, () => {},
    (id, result) => changes.push(`${id}:${result ? "result" : "task"}`));
  const api = service.requests();
  const id = await api.assignTask({agent, prompt:"Look"});
  await service.tick();
  expect(changes).toEqual([`${agent}:task`, `${agent}:task`, `${agent}:result`]);
  const inbox = await api.inbox({filter:"unread"});
  const task = inbox.tasks[0]!;
  expect(task.id).toBe(id);
  expect(store.assistant.conversations({id:agent,scope:"agent"},task.thread!).messages.at(-1)?.body).toBe("Report");
  const change = {kind:"tasks" as const, agent, result:true};
  expect(affectedMeeting(change)).toBeUndefined();
  expect(affectsConversation(change, {id:agent, scope:"agent"})).toBe(true);
  expect(affectsConversation({...change, result:false}, {id:agent, scope:"agent"})).toBe(false);
  expect(affectsConversation(change, {id:agent})).toBe(false);
  expect((await api.inboxCounts({})).total).toBe(1);
  await api.changeTask({id, agent, action:"seen"});
  expect((await api.inboxCounts({})).total).toBe(0);
});
