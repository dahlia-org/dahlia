import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { emptyMemory } from "../src/contract/assistant";
import type { CalendarEntry } from "../src/contract/calendar";
import { templates } from "../src/contract/agents";
import { Calendar } from "../src/main/calendar";
import { Automation } from "../src/main/automation";
import { nextRun } from "../src/storage/schedules";
import { databaseName, type Store } from "../src/storage/store";
import { automaticModel, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const blank = {id:"", name:"Prep", soul:"", skills:[], memory:emptyMemory, dreaming:false,
  paused:false, revision:0, language:"日本語", ...automaticModel};
const prep = templates[0].schedules[0];
const weekly = templates[3].schedules[0];
const hour = 3600000;

function occurrence(start: number): CalendarEntry {
  return {event:"event", series:"weekly", start, end:start + hour, title:"Review", url:"https://meet.google.com/private",
    participants:"Private attendee", location:"Private location", description:"Private description", hasGuests:true};
}

function setup(store: Store, read: () => Promise<CalendarEntry[]>) {
  configureModel(store);
  store.preferences.save({...store.preferences.read(), calendar:true, includeAllDay:true, includeDeclined:true, includeAway:true});
  const calendar = new Calendar(store, async()=>({entries:await read(),missing:[]}), () => {}, () => false);
  const prompts: string[] = [];
  const runner = new Automation(store, {complete:async input => { prompts.push(input.prompt); return "Report"; }},
    () => "idle", () => {}, () => {}, () => {}, calendar);
  return {runner, calendar, prompts};
}

test("template schedules are optional, scoped to the new agent, and created atomically", () => {
  using fixture = new LibraryFixture();
  const {assistant, tasks} = fixture.store;
  expect(() => assistant.saveAgent({...blank, initialSchedules:[prep, {...weekly, minutes:1500}]})).toThrow();
  expect(assistant.agents()).toHaveLength(0);
  const id = assistant.saveAgent({...blank, ...templates[0]});
  expect(tasks.inbox(id).schedules).toHaveLength(0);
  expect(() => assistant.saveAgent({...assistant.agent(id), initialSchedules:[prep]})).toThrow();
  const second = assistant.saveAgent({...blank, initialSchedules:[prep, weekly], paused:true});
  expect(tasks.preparations.enabled()).toBe(false);
  expect(tasks.inbox(second).schedules.map(item => item.trigger)).toEqual(["preparation", "weeklyReview"]);
  const monday = new Date(2026, 11, 21, 8).getTime();
  expect(nextRun({...weekly, agent:second}, monday - 1)).toBe(monday);
  expect(nextRun({...weekly, agent:second}, monday)).toBe(new Date(2026, 11, 28, 8).getTime());
});

test("meeting preparation filters occurrences, deduplicates across restarts and only shares previous series summaries", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const now = Date.now();
  const next = occurrence(now + 24 * hour);
  const events = [next, next, occurrence(now), occurrence(now + 25 * hour), {...next,event:"day",allDay:true},
    {...next,event:"away",away:true}, {...next,event:"declined",response:"declined" as const}];
  const {runner} = setup(store, async () => events);
  const agent = store.assistant.saveAgent({...blank, initialSchedules:[prep]});
  for (let index = 1; index <= 7; index++) {
    const item = occurrence(now - index * 2 * hour);
    const id = store.library.link({...item, series:index === 1 ? "other" : "weekly"});
    store.documents.save({id,kind:"summary",base:null,body:`Summary ${index}`});
    if (index === 2) store.library.organize({id,trashed:true});
  }
  await runner.discoverPreparations();
  expect(store.tasks.inbox(agent).tasks).toHaveLength(1);
  const reopened = fixture.reopen();
  const fresh = setup(reopened, async () => events.map(event => ({...event, title:"Updated"})));
  await fresh.runner.discoverPreparations();
  await fresh.runner.tick();
  await fresh.runner.discoverPreparations();
  expect(reopened.tasks.inbox(agent).tasks).toHaveLength(1);
  expect(fresh.prompts).toHaveLength(1);
  expect(JSON.parse(fresh.prompts[0]!)).toEqual({request:prep.prompt,upcoming:{title:"Updated",start:next.start,end:next.end,
    summaries:[3,4,5].map(index => ({start:now - index * 2 * hour,summary:`Summary ${index}`}))}});
  const task = reopened.tasks.inbox(agent).tasks[0]!;
  reopened.tasks.reply({id:task.id,agent,revision:task.revision,action:"followUp",prompt:"More"});
  await fresh.runner.tick();
  expect(JSON.parse(fresh.prompts[1]!).upcoming).toBeUndefined();
});

test("a cancelled, moved, reclassified or revoked meeting never reaches the provider", async () => {
  for (const mode of ["cancel", "move", "series", "decline", "calendar", "schedule", "source", "filter"]) {
    using fixture = new LibraryFixture();
    const {store} = fixture;
    const next = occurrence(Date.now() + hour);
    let events = [next];
    const {runner, prompts, calendar} = setup(store, async () => events);
    const agent = store.assistant.saveAgent({...blank, initialSchedules:[prep]});
    await runner.discoverPreparations();
    const schedule = store.tasks.inbox(agent).schedules[0]!;
    if (mode === "cancel") events = [];
    if (mode === "move") events = [occurrence(next.start + 1)];
    if (mode === "series") events = [{...next,series:"unrelated"}];
    if (mode === "decline") events = [{...next,response:"declined"}];
    if (mode === "calendar") store.preferences.save({...store.preferences.read(),calendar:false});
    if (mode === "schedule") store.tasks.changeSchedule({id:schedule.id,agent,action:"delete"});
    if (mode === "filter") {
      store.preferences.save({...store.preferences.read(),includeSolo:false});
      events = [{...next,hasGuests:false}];
    }
    const running = runner.tick();
    if (mode === "source") calendar.reset();
    await running;
    expect(prompts,mode).toEqual([]);
    expect(store.tasks.inbox(agent).tasks[0]?.status,mode).toBe(mode === "schedule" ? "cancelled" : "failed");
  }
});

test("editing or removing a schedule revokes unsent tasks before any more calendar reads", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent({...blank, initialSchedules:[prep, prep]});
  const [first, second] = store.tasks.inbox(agent).schedules;
  let reads = 0;
  const {runner, prompts} = setup(store, async () => { reads++; return [occurrence(Date.now() + hour)]; });
  await runner.discoverPreparations();
  store.tasks.schedule({...first!, prompt:"Different instructions"});
  store.tasks.changeSchedule({id:second!.id, agent, action:"delete"});
  await runner.tick();
  expect(reads).toBe(1);
  expect(prompts).toHaveLength(0);
  const tasks = fixture.reopen().tasks;
  expect(tasks.inbox(agent).tasks).toHaveLength(2);
  for (const item of tasks.inbox(agent).tasks) {
    expect(item).toMatchObject({status:"cancelled", hold:"revoked"});
    expect(() => tasks.changeTask({id:item.id, agent, action:"retry"})).toThrow("予定");
  }
});

test("pausing during a calendar read holds work until a fresh recheck, without blocking manual follow-ups", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent({...blank, initialSchedules:[prep]});
  const schedule = store.tasks.inbox(agent).schedules[0]!;
  const next = occurrence(Date.now() + hour);
  const pending = Promise.withResolvers<CalendarEntry[]>();
  let reads = 0;
  const {runner, prompts} = setup(store, async () => ++reads === 2 ? pending.promise : [next]);
  await runner.discoverPreparations();
  const refresh = runner.tick();
  store.tasks.changeSchedule({...schedule,action:"pause"});
  pending.resolve([next]);
  await refresh;
  await runner.tick();
  expect(prompts).toHaveLength(0);
  expect(reads).toBe(2);
  expect(store.tasks.inbox(agent).tasks[0]).toMatchObject({status:"pending",hold:"paused"});
  store.tasks.changeSchedule({...schedule,action:"resume"});
  await runner.tick();
  expect(reads).toBe(3);
  const {id, revision} = store.tasks.inbox(agent).tasks[0]!;
  store.tasks.reply({id,agent,revision,action:"followUp",prompt:"Continue"});
  store.tasks.changeSchedule({...schedule,action:"delete"});
  await runner.tick();
  expect(prompts).toHaveLength(2);
  expect(JSON.parse(prompts[1]!).upcoming).toBeUndefined();
});

test("v26 restores schedule ownership and rejects changed recording triggers before sending", () => {
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  const agent = store.assistant.saveAgent({...blank, initialSchedules:[{...prep,trigger:"started"},weekly]});
  const [started, review] = store.tasks.inbox(agent).schedules;
  store.recordings.started(store.beginRecording(id).recording,Date.now());
  store.tasks.recordings.drain();
  store.tasks.changeSchedule({...review!, action:"run"});
  store.tasks.changeSchedule({...review!, action:"pause"});
  store.close();
  const old = new Database(join(fixture.root,databaseName));
  old.exec("DROP VIEW held_tasks; DROP TABLE task_schedules; PRAGMA user_version=26");
  old.run("UPDATE schedules SET trigger='finished' WHERE id=?",[started!.id]);
  old.close();
  const {tasks} = fixture.reopen();
  expect(tasks.claim()).toBeNull();
  expect(tasks.inbox(agent).tasks.map(task => task.hold)).toEqual(["paused","revoked"]);
  tasks.changeSchedule({...review!, action:"resume"});
  const task = tasks.claim()!;
  tasks.changeSchedule({...review!, action:"pause"});
  expect(tasks.ready(task)).toBe(false);
  expect(tasks.inbox(agent).tasks[0]?.status).toBe("pending");
});

test("a slow calendar check does not block a manual task or revive cancelled work", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const next = occurrence(Date.now() + hour);
  const pending = Promise.withResolvers<CalendarEntry[]>();
  let reads = 0;
  const {runner, prompts} = setup(store, async () => ++reads === 1 ? [next] : pending.promise);
  const agent = store.assistant.saveAgent({...blank, initialSchedules:[prep]});
  await runner.discoverPreparations();
  const id = store.tasks.inbox(agent).tasks[0]!.id;
  const refreshing = runner.tick();
  store.tasks.assign({agent,prompt:"Manual"});
  await runner.tick();
  expect(prompts.map(prompt => JSON.parse(prompt))).toEqual([{request:"Manual"}]);
  store.tasks.changeTask({agent,id,action:"cancel"});
  pending.resolve([next]);
  await refreshing;
  expect(prompts).toHaveLength(1);
});

test("meeting preparation has a turn even with a backlog of regular automatic jobs", async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const next=occurrence(Date.now()+hour);
  const {runner,prompts}=setup(store,async()=>[next]);
  const agent=store.assistant.saveAgent({...blank,initialSchedules:[prep]});
  for (const prompt of ["One","Two"]) {
    const id=store.tasks.schedule({agent,minutes:15,trigger:"interval",prompt});
    store.tasks.changeSchedule({agent,id,action:"run"});
  }
  await runner.discoverPreparations();
  for (let index=0;index<3;index++) await runner.tick();
  expect(prompts.map(prompt=>JSON.parse(prompt).request)).toEqual(["One",prep.prompt,"Two"]);
});

test("weekly reviews are limited to the last seven days and exclude notes, trash and prior revisions", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {runner, prompts} = setup(store, async () => []);
  const agent = store.assistant.saveAgent({...blank, initialSchedules:[weekly]});
  const schedule = store.tasks.inbox(agent).schedules[0]!;
  const now = Date.now();
  for (let index = 1; index <= 23; index++) {
    const id = crypto.randomUUID();
    store.materialize({id, title:`Meeting ${index}`, created:now - (index === 1 ? 192 : index) * hour, note:"Private note"});
    const base = store.documents.save({id,kind:"summary",base:null,body:"Prior"}).current;
    store.documents.save({id,kind:"summary",base,body:`Summary ${index}`});
    if (index === 2) store.library.organize({id,trashed:true});
  }
  store.tasks.changeSchedule({agent, id:schedule.id, action:"run"});
  await runner.tick();
  const report = JSON.parse(prompts[0]!).weeklyReview;
  expect(report.meetings).toEqual(Array.from({length:20}, (_, position) => ({title:`Meeting ${position+3}`,
    created:now - (position+3)*hour,summary:`Summary ${position+3}`})));
  store.tasks.changeSchedule({agent, id:schedule.id, action:"run"});
  store.tasks.changeSchedule({agent, id:schedule.id, action:"pause"});
  await runner.tick();
  expect(prompts).toHaveLength(1);
});
