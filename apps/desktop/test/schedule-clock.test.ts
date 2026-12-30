import { advanceClock, nextCron } from "../src/storage/schedule-clock";
import { afterEach, beforeEach, expect, test } from "bun:test";
import { emptyMemory } from "../src/contract/assistant";
import { LibraryFixture } from "./fixtures/library";

const original = process.env.TZ;
beforeEach(()=>{ process.env.TZ = "Asia/Tokyo"; });
afterEach(()=>{
  if (original === undefined) delete process.env.TZ;
  else process.env.TZ = original;
});

function owner(fixture:LibraryFixture) {
  const agent = fixture.store.assistant.saveAgent({id:"",name:"Daily",soul:"",skills:[],memory:emptyMemory,
    dreaming:false,paused:false,revision:0});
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
  const cron=tasks.schedule({...schedule,trigger:"cron",cron:"0 9 * * 1-5",minutes:0},start);
  const interval = tasks.schedule({...schedule,trigger:"interval",minutes:120},start);
  process.env.TZ = "America/Los_Angeles";
  tasks.dispatch(start+100);
  expect(tasks.inbox().tasks).toHaveLength(0);
  expect(tasks.findSchedule(schedule.agent,daily).due).toBe(Date.parse("2026-12-21T09:00-08:00"));
  expect(tasks.findSchedule(schedule.agent,cron).due).toBe(Date.parse("2026-12-21T09:00-08:00"));
  expect(tasks.findSchedule(schedule.agent,interval).due).toBe(start+7200000);
  process.env.TZ = "Pacific/Auckland";
  tasks.dispatch(start+200);
  expect(tasks.inbox().tasks).toHaveLength(0);
  expect(tasks.findSchedule(schedule.agent,daily).due).toBe(Date.parse("2026-12-22T09:00+13:00"));
  expect(tasks.findSchedule(schedule.agent,cron).due).toBe(Date.parse("2026-12-22T09:00+13:00"));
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

test("reopening preserves an overdue timer, coalesces missed weekdays and does not move the next fire on a manual run",()=>{
  using fixture = new LibraryFixture();
  const schedule = owner(fixture);
  const id = fixture.store.tasks.schedule({...schedule,trigger:"weekday"},Date.parse("2026-01-01T08:00+09:00"));
  const {tasks} = fixture.reopen();
  const now = Date.parse("2026-12-20T16:00+09:00");
  tasks.dispatch(now);
  tasks.dispatch(now+1);
  expect(tasks.inbox().tasks).toHaveLength(1);
  tasks.changeSchedule({agent:schedule.agent,id,action:"run"});
  expect(tasks.inbox().tasks).toHaveLength(2);
  expect(tasks.findSchedule(schedule.agent,id).due).toBe(Date.parse("2026-12-21T09:00+09:00"));
});

test("cron skips a repeated local slot after travel but keeps later slots on the same day",()=>{
  using fixture=new LibraryFixture();
  const schedule=owner(fixture);
  const tokyo=Date.parse("2026-12-21T09:00+09:00");
  const id=fixture.store.tasks.schedule({...schedule,trigger:"cron",minutes:0,cron:"0 9,15 * * *"},tokyo-1);
  fixture.store.tasks.dispatch(tokyo);
  process.env.TZ="America/Los_Angeles";
  const {tasks}=fixture.reopen();
  tasks.dispatch(Date.parse("2026-12-21T09:00-08:00"));
  expect(tasks.inbox().tasks).toHaveLength(1);
  expect(tasks.findSchedule(schedule.agent,id).due).toBe(Date.parse("2026-12-21T15:00-08:00"));
});

test("cron uses the first valid minute in a gap and skips repeated minutes in a fold",()=>{
  process.env.TZ="America/Los_Angeles";
  const gap=Date.parse("2026-03-08T03:00-07:00");
  expect(nextCron("30 2,3 * * *",gap-1)).toBe(gap);
  expect(nextCron("30 2,3 * * *",gap)).toBe(gap+1800000);
  expect(nextCron("* * * * *",Date.parse("2026-11-01T01:59-07:00"))).toBe(Date.parse("2026-11-01T02:00-08:00"));
  const missed=advanceClock({trigger:"cron",minutes:0,prompt:"Daily",cron:"0,30 1 * * *",
    anchor:Date.parse("2026-11-01T00:59-07:00"),lastDay:null},Date.parse("2026-11-01T01:03-08:00"));
  expect(missed).toMatchObject({fire:true,due:Date.parse("2026-11-02T01:00-08:00")});
  const fold=Date.parse("2026-11-01T01:15-08:00");
  expect(nextCron("* * * * *",fold)).toBe(fold+60000);
});
