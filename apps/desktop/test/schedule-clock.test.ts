import { afterEach, beforeEach, expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { emptyMemory } from "../src/contract/assistant";
import { databaseName } from "../src/storage/store";
import { LibraryFixture } from "./fixtures/library";

const original = process.env.TZ;
beforeEach(()=>{ process.env.TZ = "Asia/Tokyo"; });
afterEach(()=>{
  if (original === undefined) delete process.env.TZ;
  else process.env.TZ = original;
});

function owner(fixture:LibraryFixture) {
  const agent = fixture.store.assistant.saveAgent({id:"",name:"Daily",soul:"",skills:[],memory:emptyMemory,
    remember:false,dreaming:false,paused:false,revision:0,language:"English"});
  return {agent,trigger:"daily" as const,minutes:540,prompt:"Daily briefing"};
}

test("a westbound flight across the date line cannot repeat a fired day after restart or rename",()=>{
  using fixture = new LibraryFixture();
  const schedule = owner(fixture);
  const tokyo = Date.parse("2026-12-21T09:00+09:00");
  const id = fixture.store.tasks.schedule(schedule,tokyo-1);
  fixture.store.tasks.dispatch(tokyo);
  fixture.store.tasks.schedule({...schedule,id,name:"Briefing"},tokyo+1);
  process.env.TZ = "America/Los_Angeles";
  const {tasks} = fixture.reopen();
  tasks.dispatch(tokyo+1000);
  const tomorrow = Date.parse("2026-12-22T09:00-08:00");
  expect(tasks.findSchedule(schedule.agent,id).due).toBe(tomorrow);
  tasks.dispatch(tomorrow-1);
  expect(tasks.inbox().tasks).toHaveLength(1);
  tasks.dispatch(tomorrow);
  expect(tasks.inbox().tasks).toHaveLength(2);
});

test("moving before first fire follows local time without changing elapsed timers or accepting an earlier occurrence",()=>{
  using fixture = new LibraryFixture();
  const schedule = owner(fixture);
  const {tasks} = fixture.store;
  const start = Date.parse("2026-12-21T08:00+09:00");
  const daily = tasks.schedule(schedule,start);
  const interval = tasks.schedule({...schedule,trigger:"interval",minutes:120},start);
  process.env.TZ = "America/Los_Angeles";
  tasks.dispatch(start+100);
  expect(tasks.inbox().tasks).toHaveLength(0);
  expect(tasks.findSchedule(schedule.agent,daily).due).toBe(Date.parse("2026-12-21T09:00-08:00"));
  expect(tasks.findSchedule(schedule.agent,interval).due).toBe(start+7200000);
  process.env.TZ = "Pacific/Auckland";
  tasks.dispatch(start+200);
  expect(tasks.inbox().tasks).toHaveLength(0);
  expect(tasks.findSchedule(schedule.agent,daily).due).toBe(Date.parse("2026-12-22T09:00+13:00"));
});

test("spring gaps use the first valid minute and repeated times fire once",()=>{
  using fixture = new LibraryFixture();
  process.env.TZ = "America/Los_Angeles";
  const schedule = owner(fixture);
  const {tasks} = fixture.store;
  const id = tasks.schedule({...schedule,minutes:150},Date.parse("2026-03-08T00:00-08:00"));
  expect(tasks.findSchedule(schedule.agent,id).due).toBe(Date.parse("2026-03-08T03:00-07:00"));
  tasks.dispatch(Date.parse("2026-03-08T03:00-07:00"));
  tasks.schedule({...schedule,id,minutes:90},Date.parse("2026-11-01T00:00-07:00"));
  tasks.dispatch(Date.parse("2026-11-01T01:30-07:00"));
  tasks.dispatch(Date.parse("2026-11-01T01:30-08:00"));
  expect(tasks.inbox().tasks).toHaveLength(2);
  expect(tasks.findSchedule(schedule.agent,id).due).toBe(Date.parse("2026-11-02T01:30-08:00"));
});

test("v30 preserves an overdue timer, coalesces missed weekdays and does not move the next fire on a manual run",()=>{
  using fixture = new LibraryFixture();
  const schedule = owner(fixture);
  const id = fixture.store.tasks.schedule({...schedule,trigger:"weekday"},Date.parse("2026-01-01T08:00+09:00"));
  fixture.store.close();
  const old = new Database(join(fixture.root,databaseName));
  old.exec("DROP TABLE schedule_clocks; PRAGMA user_version=30");
  old.close();
  const {tasks} = fixture.reopen();
  const now = Date.parse("2026-12-20T16:00+09:00");
  tasks.dispatch(now);
  tasks.dispatch(now+1);
  expect(tasks.inbox().tasks).toHaveLength(1);
  tasks.changeSchedule({agent:schedule.agent,id,action:"run"});
  expect(tasks.inbox().tasks).toHaveLength(2);
  expect(tasks.findSchedule(schedule.agent,id).due).toBe(Date.parse("2026-12-21T09:00+09:00"));
});
