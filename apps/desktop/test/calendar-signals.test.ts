import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { emptyMemory } from "../src/contract/assistant";
import type { CalendarEntry, CalendarLoad } from "../src/contract/calendar";
import { calendarRule, type CalendarRule } from "../src/contract/calendar-signals";
import { prepareSchedule } from "../src/main/agent-actions/schedules";
import { Automation } from "../src/main/automation";
import { Calendar } from "../src/main/calendar";
import { agendaNote, dueAgendas } from "../src/storage/calendar-agenda";
import { databaseName, type Store } from "../src/storage/store";
import { taskLabel } from "../src/ui/agents/task-label";
import { automaticModel, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const hour=3600000;
const daily = {dailyAt:"00:00",acceptedOnly:false};
const rule = {...daily,weeklyAt:"08:00",weekday:2,leadHours:0.5,acceptedOnly:true};
const monday = new Date(2024,11,30,8).getTime();

function event(start:number,overrides:Partial<CalendarEntry>={}):CalendarEntry {
  return {event:"event",series:"weekly",provider:"mac",start,end:start+hour, title:"Review",response:"accepted",
    calendarPage:"ical://ekevent/Private:secret?method=show&options=more",
    url:"https://example.org/secret",description:"Private agenda",location:"Private room",participants:"Private guest",...overrides};
}

function create(store:Store,calendar:CalendarRule) {
  configureModel(store);
  store.preferences.save({...store.preferences.read(),calendar:true,calendarSource:"both"});
  const agent=store.assistant.saveAgent({id:"",name:"Planner",soul:"",skills:[],memory:emptyMemory,dreaming:false,
    paused:false,revision:0,language:"日本語",...automaticModel});
  const id=store.tasks.schedule({agent,trigger:"calendar",minutes:0,prompt:"Plan",calendar});
  return {id,agent};
}

function setup(store:Store,read:()=>Promise<CalendarLoad>,beforeSend?:()=>void) {
  const calendar=new Calendar(store,read,()=>{},()=>false);
  const prompts:string[]=[];
  const runner=new Automation(store,{complete:async input=>{
    beforeSend?.();
    input.beforeSend?.();
    prompts.push(input.prompt);
    return "Report";
  }},()=>"idle",()=>{},()=>{},()=>{},calendar,()=>"ja");
  return {runner,prompts,calendar};
}

test("calendar rules reject incomplete timing, invalid weekdays, non-finite offsets and missing consent filters",()=>{
  for (const input of [{},{dailyAt:"9:00"},{weeklyAt:"08:00"},{weeklyAt:"08:00",weekday:0},{weekday:2,dailyAt:"09:00"},
    {leadHours:NaN},{leadHours:0},{leadHours:168},{leadHours:0.1,acceptedOnly:null}]) {
    expect(()=>calendarRule({acceptedOnly:false,...input} as CalendarRule)).toThrow();
  }
  expect(calendarRule(rule)).toEqual(rule);
});

test("calendar periods use the local weekday, midnight, and ISO week year without backfilling a missed weekday",()=>{
  expect(dueAgendas(rule,monday-1).map(item=>item.key)).toEqual(["daily:2024-12-30"]);
  expect(dueAgendas(rule,monday)).toEqual([
    {kind:"dailyAgenda",key:"daily:2024-12-30",until:new Date(2024,11,31).getTime()},
    {kind:"weeklyAgenda",key:"weekly:2025-W01",until:monday+168*hour},
  ]);
  expect(dueAgendas(rule,monday+24*hour).map(item=>item.key)).toEqual(["daily:2024-12-31"]);
  expect(dueAgendas({...rule,weekday:6},new Date(2021,0,1,20).getTime())[1]?.key).toBe("weekly:2020-W53");
});

test("the agenda counts only matching occurrences and fits the earliest names, conditions and remainder into 500 characters",()=>{
  const items=Array.from({length:100},(_,index)=>event(monday+index*1000,{title:`Entry ${index} 💐`,event:String(index)})).reverse();
  const note=agendaNote(dueAgendas(rule,monday)[0]!,rule,items,monday,true,"ja");
  expect(Array.from(note).length).toBeLessThanOrEqual(500);
  expect(note).toContain("取得できた");
  expect(note).toContain("承諾した");
  expect(note).toContain("Entry 0 💐");
  expect(note).not.toContain("Entry 99");
  expect(note).toContain(`ほか ${100-(note.match(/Entry /g)?.length ?? 0)} 件`);
  const unsent=agendaNote(dueAgendas(rule,monday)[0]!,rule,[event(monday,{title:"x".repeat(10000)})],monday,true,"en");
  expect(unsent).toContain("1 more");
  expect(unsent).not.toContain("xxxx");
});

test("one source delivers a day, week and meeting atomically without expanding the legacy summary grant",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {agent,id}=create(store,rule);
  const upcoming=event(monday+hour/2);
  const entries=[upcoming,upcoming,event(monday+hour,{title:"Later"}),event(monday+hour/2+60000,{title:"Outside lead"}),
    event(monday-hour*8,{title:"Holiday",allDay:true,end:monday+hour*16}),event(monday+24*hour,{title:"Tomorrow"}),
    event(monday+168*hour,{title:"Beyond week"}),event(monday-hour,{title:"Ended"}),
    ...(["declined","tentative","unknown","unconfirmed"] as const).map(response=>event(monday+1000,{event:response,title:response,response}))];
  const snapshot={entries,preparations:[],missing:["google" as const]};
  expect(store.tasks.calendarSignals.dispatch(snapshot,monday,"ja")).toBe(3);
  const inbox=store.tasks.inbox(agent);
  expect(inbox.tasks.every(task=>task.prompt==="Plan" && task.executionModel?.model==="mock")).toBe(true);
  expect(inbox.schedules[0]).toMatchObject({id,calendar:rule,due:null});
  const notes=inbox.tasks.map(task=>task.calendarNote!).join("\n");
  expect(notes).not.toMatch(/declined|tentative|unknown|unconfirmed|Beyond week|Ended|Private|secret/);
  expect(notes.match(/Holiday/g)).toHaveLength(2);
  expect(notes.match(/Tomorrow/g)).toHaveLength(1);
  expect(notes.match(/Review/g)).toHaveLength(3);
  const reopened=fixture.reopen();
  expect(reopened.tasks.calendarSignals.dispatch({...snapshot,missing:[]},monday+1000,"en")).toBe(0);
  expect(reopened.tasks.inbox(agent).tasks.map(task=>task.calendarNote)).toEqual(inbox.tasks.map(task=>task.calendarNote));
  expect(reopened.tasks.calendarSignals.dispatch({entries:[],preparations:[],missing:[]},monday+2000,"ja")).toBe(1);
  expect(reopened.tasks.inbox(agent).tasks.filter(task=>task.hold==="revoked")).toHaveLength(1);
  expect(reopened.tasks.calendarSignals.dispatch(snapshot,monday+3000,"ja")).toBe(0);
});

test("only the original pre-meeting notification can open its saved event page after restart",async()=>{
  using fixture=new LibraryFixture();
  const {agent}=create(fixture.store,{...daily,leadHours:1});
  const item=event(monday+60000);
  const snapshot={entries:[item],preparations:[],missing:[]};
  fixture.store.tasks.calendarSignals.dispatch(snapshot,monday,"en");
  const store=fixture.reopen();
  const inbox=store.tasks.inbox(agent);
  expect(inbox.tasks.filter(task=>task.hasCalendarPage)).toHaveLength(1);
  expect(JSON.stringify([inbox,store.tasks.events({agent})])).not.toContain("ekevent");
  const task=inbox.tasks.find(task=>task.hasCalendarPage)!.id;
  const day=inbox.tasks.find(task=>!task.hasCalendarPage)!.id;
  const calls:string[][]=[];
  const api=new Calendar(store,async()=>{throw new Error("Unexpected lookup");},()=>{},(url,apps)=>{
    calls.push([url,...apps]);
    return true;
  }).requests(()=>{});
  await expect(api.openCalendarPage({agent:"other",task})).rejects.toThrow("予定を開けません");
  await expect(api.openCalendarPage({agent,task:day})).rejects.toThrow("予定を開けません");
  store.tasks.calendarSignals.dispatch({...snapshot,entries:[]},monday+1000,"en");
  await api.openCalendarPage({agent,task});
  expect(calls).toEqual([[item.calendarPage!]]);
});

test("daily and pre-meeting signals use titles and times only, the original note survives a rename and is not resent on reply",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {agent}=create(store,{...daily,leadHours:1});
  const now=Date.now();
  const item=event(now+60000,{response:"tentative"});
  const prior=store.library.link(event(now-2*hour));
  store.documents.save({id:prior,kind:"summary",base:null,body:"Private series summary"});
  let title="Review";
  const {runner,prompts}=setup(store,async()=>({entries:[{...item,title}],missing:[]}));
  await runner.discoverPreparations();
  expect(prompts).toHaveLength(0);
  expect(store.tasks.events({agent,filter:"meetings"}).events.map(item=>item.kind).sort()).toEqual(["beforeMeeting","dailyAgenda"]);
  title="Changed";
  await runner.tick();
  await runner.tick();
  expect(prompts).toHaveLength(2);
  expect(prompts.join()).not.toMatch(/Private|secret|Changed|summaries/);
  expect(JSON.parse(prompts[1]!).calendar.note).toContain("Review");
  const {id,revision}=store.tasks.inbox(agent).tasks[0]!;
  store.tasks.reply({agent,id,revision,action:"followUp",prompt:"More"});
  await runner.tick();
  expect(JSON.parse(prompts[2]!).calendar).toBeUndefined();
});

test("a missing provider defers rather than drops its signal, while reconciling moved events even when paused",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const schedule=create(store,{acceptedOnly:true,leadHours:4});
  const item=event(Date.now()+hour);
  let page:CalendarLoad={entries:[item],missing:[]};
  const {runner,prompts,calendar}=setup(store,async()=>page);
  await runner.discoverPreparations();
  page={entries:[],missing:["mac"]};
  await runner.tick();
  await runner.discoverPreparations();
  const waiting=store.tasks.inbox(schedule.agent).tasks[0]!;
  expect(waiting.status).toBe("pending");
  expect(waiting.calendarRetryAt).toBeGreaterThan(Date.now());
  expect(taskLabel(waiting)).toBe("カレンダーの再確認待ち");
  expect(store.tasks.events({agent:schedule.agent}).events[0]?.calendarRetryAt).toBe(waiting.calendarRetryAt);
  store.tasks.changeSchedule({...schedule,action:"pause"});
  page={entries:[{...item,start:item.start+hour}],missing:[]};
  calendar.reset();
  await runner.discoverPreparations();
  expect(store.tasks.inbox(schedule.agent).tasks[0]).toMatchObject({status:"cancelled",hold:"revoked"});
  store.tasks.changeSchedule({...schedule,action:"resume"});
  await runner.discoverPreparations();
  page={entries:[{...page.entries[0]!,response:"tentative"}],missing:[]};
  await runner.tick();
  expect(store.tasks.inbox(schedule.agent).tasks.map(item=>item.status)).toEqual(["cancelled","cancelled"]);
  expect(prompts).toEqual([]);
});

test("a failed refresh never schedules a retry past the start or reads an already expired occurrence",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {agent}=create(store,{acceptedOnly:false,leadHours:1});
  const now=Date.now();
  const start=now+30000;
  store.tasks.calendarSignals.dispatch({preparations:[],missing:[],entries:[event(start),event(now-1)]},now-1000,"en");
  let reads=0;
  const {runner,prompts}=setup(store,async()=>{reads++;throw new Error("Offline");});
  await runner.tick();
  expect(reads).toBe(0);
  await runner.tick();
  expect(reads).toBe(1);
  expect(store.tasks.inbox(agent).tasks).toEqual(expect.arrayContaining([
    expect.objectContaining({status:"cancelled",hold:"revoked"}),
    expect.objectContaining({status:"pending",calendarRetryAt:start}),
  ]));
  expect(prompts).toEqual([]);
});

test("a refresh cannot cancel a new retry of the same task",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {agent}=create(store,{acceptedOnly:false,leadHours:1});
  const item=event(Date.now()+300000);
  store.tasks.calendarSignals.dispatch({preparations:[],missing:[],entries:[item]},Date.now(),"en");
  const {id,revision}=store.tasks.inbox(agent).tasks[0]!;
  let refresh=true;
  const {runner,prompts}=setup(store,async()=>{
    if (!refresh) return {entries:[item],missing:[]};
    store.tasks.changeTask({id,revision,agent,action:"cancel"});
    store.tasks.changeTask({id,revision,agent,action:"retry",expected:store.tasks.models.automaticRetry(agent)});
    refresh=false;
    return {entries:[],missing:[]};
  });
  await runner.tick();
  expect(store.tasks.inbox(agent).tasks[0]).toMatchObject({status:"pending",hold:null});
  await runner.tick();
  expect(prompts).toHaveLength(1);
});

test("expanding selected calendars preserves queued notes; narrowing only revokes affected sources and mixed agendas",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {agent}=create(store,{...daily,leadHours:1});
  const select=(mac:string[]|null,google:string[])=>store.preferences.save({...store.preferences.read(),calendarSelection:{mac,google}});
  select(["work"],["primary"]);
  const entries=[event(monday+1000),event(monday+2000,{provider:"google",event:"second"})];
  store.tasks.calendarSignals.dispatch({entries,preparations:[],missing:[]},monday,"en");
  select(["work","home"],["primary","team"]);
  select(null,["primary","team"]);
  expect(store.tasks.inbox(agent).tasks.map(item=>item.status)).toEqual(["pending","pending","pending"]);
  select(null,["team"]);
  expect(store.tasks.inbox(agent).tasks.map(item=>item.status)).toEqual(["cancelled","pending","cancelled"]);
  select(["work"],["team"]);
  expect(store.tasks.inbox(agent).tasks.every(item=>item.hold==="revoked")).toBe(true);
});

test("account removal, disconnection and rule edits invalidate unsent notes even during provider setup",async()=>{
  for (const action of ["disconnect","account","edit"]) {
    using fixture=new LibraryFixture();
    const {store}=fixture;
    const schedule=create(store,daily);
    const {runner,prompts}=setup(store,async()=>({entries:[event(Date.now())],missing:[]}),()=>{
      if (action==="account") store.preferences.googleCalendarChanged();
      if (action==="disconnect") store.preferences.save({...store.preferences.read(),calendar:false});
      if (action==="edit") store.tasks.schedule({...store.tasks.findSchedule(schedule.agent,schedule.id),calendar:rule});
    });
    await runner.discoverPreparations();
    await runner.tick();
    expect(prompts).toEqual([]);
    const task=store.tasks.inbox(schedule.agent).tasks[0]!;
    expect(task.hold).toBe("revoked");
    expect(()=>store.tasks.changeTask({agent:schedule.agent,id:task.id,action:"retry"})).toThrow();
  }
});

test("v48 clocks keep their original scope; agent rename preserves the rule but chat cannot add calendar access",()=>{
  using fixture=new LibraryFixture();
  const {agent,id}=create(fixture.store,daily);
  fixture.store.tasks.changeSchedule({agent,id,action:"delete"});
  const timer=fixture.store.tasks.schedule({agent,trigger:"daily",minutes:480,prompt:"Timer"});
  fixture.store.close();
  const old=new Database(join(fixture.root,databaseName));
  old.exec("DROP TABLE calendar_signals; ALTER TABLE schedules DROP COLUMN calendarRule; PRAGMA user_version=48");
  old.close();
  const store=fixture.reopen();
  expect(store.tasks.findSchedule(agent,timer).calendar).toBeUndefined();
  expect(store.tasks.calendarSignals.needsSnapshot()).toBe(false);
  const schedule_id=store.tasks.schedule({agent,trigger:"calendar",calendar:rule,minutes:0,prompt:"Plan"});
  const list=prepareSchedule(store.tasks,agent,false,{action:"list"}).apply();
  expect(list).toMatchObject({schedules:expect.arrayContaining([expect.objectContaining({id:schedule_id,calendar:rule})])});
  prepareSchedule(store.tasks,agent,false,{action:"update",schedule_id,name:"Planner"}).apply();
  prepareSchedule(store.tasks,agent,false,{action:"update",schedule_id,prompt:"Changes"}).apply();
  expect(store.tasks.findSchedule(agent,schedule_id)).toMatchObject({calendar:rule,name:"Planner",prompt:"Changes"});
  expect(()=>prepareSchedule(store.tasks,agent,false,{action:"update",schedule_id,minutes:1})).toThrow();
  expect(()=>prepareSchedule(store.tasks,agent,false,{action:"update",schedule_id,trigger:"preparation",minutes:0})).toThrow();
  expect(()=>prepareSchedule(store.tasks,agent,false,{action:"create",trigger:"calendar",minutes:0,name:"New",prompt:"Plan"})).toThrow();
  expect(()=>store.tasks.changeSchedule({agent,id:schedule_id,action:"run"})).toThrow();
});
