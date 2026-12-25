import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { emptyMemory } from "../src/contract/assistant";
import { workerSettled } from "../src/contract/tasks";
import { databaseName } from "../src/storage/store";
import { configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const initial = {id:"", name:"Worker", soul:"", skills:[], memory:emptyMemory, dreaming:false,
  paused:false, revision:0, language:"English"};

function assigned(fixture: LibraryFixture) {
  const {assistant, tasks} = fixture.store;
  const agent = assistant.saveAgent(initial);
  const target = {scope:"agent" as const, id:agent};
  const id = tasks.assign({agent, prompt:"Initial request"});
  tasks.finish(tasks.claim()!, {body:"Report"});
  const current = () => fixture.store.assistant.conversations(target).threads[0]!;
  const worker = () => current().worker!;
  const move = (settled:boolean) => ({agent, id, revision:worker().revision, placement:worker().placement, settled});
  const reply = () => fixture.store.tasks.reply({agent, id, revision:worker().revision, action:"followUp", prompt:"More"});
  return {agent, target, id, worker, move, reply, thread:current().id};
}

test("opening history for context does not read a report; only an accepted retry temporarily reopens it", () => {
  using fixture = new LibraryFixture();
  const {agent, id, worker, reply, thread, target, move} = assigned(fixture);
  const {tasks, assistant} = fixture.store;
  const first = worker();
  expect(workerSettled(first)).toBe(true);
  expect(assistant.conversations(target, thread).messages).toHaveLength(2);
  expect(tasks.counts().total).toBe(1);
  assistant.update({...target, thread, archived:true});
  expect(reply).toThrow("復元");
  expect(() => tasks.moveWorker(move(false))).toThrow();
  assistant.update({...target, thread, archived:false});
  expect(workerSettled(worker())).toBe(true);
  reply();
  expect(workerSettled(worker())).toBe(false);
  fixture.reopen();
  const queue = fixture.store.tasks;
  queue.finish(queue.claim()!, {error:"Rejected"});
  expect(workerSettled(worker())).toBe(true);
  configureModel(fixture.store);
  queue.changeTask({id, agent, action:"retry",expected:queue.models.manual()});
  const pending = queue.claim()!;
  expect(workerSettled(worker())).toBe(false);
  queue.changeTask({id, agent, action:"cancel"});
  queue.finish(pending, {body:"Late", kind:"question"});
  expect(workerSettled(worker())).toBe(true);
  expect(() => queue.changeTask({agent, id, revision:first.revision, action:"seen"})).toThrow();
  expect(queue.counts().total).toBe(1);
});

test("mark done waits for work, manual restore takes priority, and decisions remain unread", () => {
  using fixture = new LibraryFixture();
  const {agent, id, worker, reply, move} = assigned(fixture);
  const {tasks, assistant} = fixture.store;
  const other = assistant.saveAgent({...initial, name:"Another"});
  expect(() => tasks.moveWorker({...move(false), agent:other})).toThrow();
  const stale = move(false);
  reply();
  const job = tasks.claim()!;
  expect(() => tasks.moveWorker(stale)).toThrow();
  tasks.moveWorker(move(true));
  expect(worker().placement).toBe("settling");
  expect(workerSettled(worker())).toBe(false);
  tasks.finish(job, {body:"Continue?", kind:"suggestion"});
  expect(workerSettled(worker())).toBe(true);
  expect(() => tasks.changeTask({id, agent, action:"seen"})).toThrow();
  tasks.reply({id, agent, revision:worker().revision, action:"accept"});
  const accepted = tasks.claim()!;
  tasks.moveWorker(move(true));
  tasks.moveWorker(move(false));
  tasks.finish(accepted, {body:"Done"});
  expect(workerSettled(worker())).toBe(false);
  expect(tasks.counts().total).toBe(1);
});

test("personal continuation pins a task in Chat until explicitly settled again", () => {
  using fixture = new LibraryFixture();
  const {target, thread, move, worker, reply} = assigned(fixture);
  const {assistant, tasks} = fixture.store;
  assistant.append(target, thread, "user", "Private");
  expect(worker().placement).toBe("continued");
  reply();
  tasks.finish(tasks.claim()!, {body:"Report"});
  expect(workerSettled(worker())).toBe(false);
  tasks.moveWorker(move(true));
  fixture.reopen();
  expect(workerSettled(worker())).toBe(true);
});

test("v28 migration retains archives, ordinary conversations and manually continued tasks", () => {
  using fixture = new LibraryFixture();
  const {agent, thread, target} = assigned(fixture);
  const {assistant, tasks} = fixture.store;
  assistant.append(target, thread, "user", "Private");
  const ordinary = assistant.append(target, undefined, "user", "Chat");
  for (const prompt of ["Archived", "Report"]) {
    tasks.assign({agent, prompt});
    tasks.finish(tasks.claim()!, {body:"Done"});
  }
  const archived = assistant.conversations(target).threads.find(item => item.title === "Archived")!;
  assistant.update({...target, thread:archived.id, archived:true});
  fixture.store.close();
  const old = new Database(join(fixture.root, databaseName));
  old.exec(`ALTER TABLE tasks DROP COLUMN placement; ALTER TABLE tasks DROP COLUMN searchGrant;
    ALTER TABLE agents DROP COLUMN workerDenied; PRAGMA user_version=28`);
  old.close();
  const {threads} = fixture.reopen().assistant.conversations(target);
  expect(threads.find(item => item.id === ordinary)?.worker).toBeUndefined();
  expect(threads.find(item => item.id === thread)?.worker?.placement).toBe("continued");
  expect(threads.find(item => item.id === archived.id)?.archived).toBe(true);
  expect(threads.filter(item => workerSettled(item.worker)).map(item => item.title)).toEqual(["Report"]);
});
