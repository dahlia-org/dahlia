import { expect, test } from "bun:test";
import { existsSync, readFileSync, renameSync, symlinkSync } from "node:fs";
import { join } from "node:path";
import { emptyMemory } from "../src/contract/assistant";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const initial = {id: "", name: "Notes", soul: "Keep this", skills: [], memory: emptyMemory,
  remember: false, dreaming: false, paused: false, revision: 0, language: "English"};

test("agent removal retains work files by default and archives conversation and task transcripts in personal history", async () => {
  using fixture = new LibraryFixture();
  const {assistant, tasks} = fixture.store;
  const api = assistantRequests(fixture.store, async () => "unused");
  const id = assistant.saveAgent(initial);
  const home = assistant.home(id).path;
  const thread = assistant.append({scope: "agent", id}, undefined, "user", "Draft");
  const input = {id, revision: 1, trashHome: false};
  tasks.schedule({agent: id, trigger: "daily", minutes: 60, prompt: "Check"});
  tasks.assign({agent: id, prompt: "Work"});
  expect(() => api.removeAgent(input)).toThrow("待機中");
  const task = tasks.claim()!;
  expect(() => api.removeAgent(input)).toThrow("実行中");
  tasks.finish(task, {body: "Result"});
  expect(() => api.removeAgent({...input, revision: 0})).toThrow("変更");
  await api.removeAgent(input);
  const store = fixture.reopen();
  expect(store.assistant.agents()).toEqual([]);
  expect(store.tasks.counts().total).toBe(0);
  expect(store.tasks.dispatch(Date.now() + 86400000)).toBe(0);
  const personal = store.assistant.conversations({id: "", scope: "personal"}, thread);
  expect(personal.threads).toHaveLength(2);
  expect(personal.threads.every(item => item.archived)).toBe(true);
  expect(personal.messages[0]?.body).toBe("Draft");
  expect(readFileSync(join(home, "SOUL.md"), "utf8")).toBe(initial.soul);
  expect(store.assistant.saveAgent(initial)).not.toBe(id);
});

test("only explicit removal moves a verified home and a move failure preserves the full agent", () => {
  using fixture = new LibraryFixture();
  const {assistant, tasks} = fixture.store;
  const id = assistant.saveAgent(initial);
  const input = {id, revision: 1, trashHome: true};
  const home = assistant.home(id).path;
  const moved = join(fixture.root, "mock-trash");
  const thread = assistant.append({scope: "agent", id}, undefined, "user", "History");
  tasks.schedule({agent: id, trigger: "started", minutes: 0, prompt: "Event"});
  expect(() => assistant.removeAgent(input, () => { throw new Error("denied"); })).toThrow("denied");
  expect(assistant.conversations({scope: "agent", id}, thread).messages[0]?.body).toBe("History");
  expect(tasks.inbox(id).schedules).toHaveLength(1);
  assistant.removeAgent(input, path => {
    expect(path).toBe(home);
    renameSync(path, moved);
    return moved;
  });
  expect(existsSync(home)).toBe(false);
  expect(readFileSync(join(moved, "SOUL.md"), "utf8")).toBe(initial.soul);
  expect(assistant.agents()).toEqual([]);
});

test("a replacement link cannot cause removal of an unrelated directory", () => {
  using fixture = new LibraryFixture();
  const {assistant} = fixture.store;
  const id = assistant.saveAgent(initial);
  const home = assistant.home(id).path;
  const kept = join(fixture.root, "keep");
  renameSync(home, kept);
  symlinkSync(kept, home);
  let called = false;
  expect(() => assistant.removeAgent({id, revision: 1, trashHome: true}, () => { called = true; return kept; })).toThrow();
  expect(called).toBe(false);
  expect(assistant.agent(id).name).toBe(initial.name);
  expect(readFileSync(join(kept, "SOUL.md"), "utf8")).toBe(initial.soul);
});
