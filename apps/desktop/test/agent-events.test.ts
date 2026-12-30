import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { Automation } from "../src/main/automation";
import { agentEvents } from "../src/storage/agent-events";
import { databaseName, Store } from "../src/storage/store";
import { remember, withoutAgent } from "../src/ui/navigation";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";
import { microphoneAudio } from "./fixtures/meetings";

const active = {...initial,paused:false,dreaming:false};
const day = 86_400_000;
const timer = {trigger:"interval" as const, minutes:15, prompt:"Review changes"};

function editDatabase(fixture:LibraryFixture, sql:string) {
  fixture.store.close();
  const db = new Database(join(fixture.root,databaseName));
  try { db.exec(sql); } finally { db.close(); }
  return fixture.store = new Store(fixture.root);
}

test("a reminder keeps its original time and title across replies, independently of inbox read state",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const agent = store.assistant.saveAgent(active);
  const other = store.assistant.saveAgent({...active,name:"Other"});
  const at = Date.now()-1000;
  store.tasks.reminders.save({agent,at,note:"Original"},at-1);
  expect(store.tasks.dispatch(at)).toBe(1);
  expect(store.tasks.dispatch(at)).toBe(0);
  const task = store.tasks.claim()!;
  store.tasks.finish(task,{body:"When?",kind:"question"});
  store.tasks.assign({agent,prompt:"Manual"});
  const api = new Automation(store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const page = await api.agentEvents({agent,filter:"schedules"});
  expect(page.events).toMatchObject([{id:task.id,kind:"reminder",received:at,status:"completed",notice:"question",title:"Original"}]);
  const detail = await api.inbox({agent,task:task.id});
  expect(detail.tasks).toMatchObject([{preview:"When?",seen:false}]);
  expect(detail.schedules).toEqual([]);
  expect((await api.inbox({agent:other,task:task.id})).tasks).toEqual([]);
  expect(()=>store.tasks.inbox(undefined,undefined,undefined,task.id)).toThrow();
  expect(store.tasks.counts().total).toBe(1);
  store.tasks.reply({agent,id:task.id,revision:task.revision,action:"answer",prompt:"Tomorrow"},at+1);
  expect(store.tasks.events({agent}).events).toMatchObject([{title:"Original",received:at,status:"pending"}]);
  const next = store.tasks.claim()!;
  expect(next.prompt).toBe("Tomorrow");
  store.tasks.finish(next,{body:"Done"});
  store.tasks.changeTask({agent,id:task.id,action:"seen"});
  const reopened = fixture.reopen();
  expect(reopened.tasks.counts().total).toBe(0);
  expect(reopened.tasks.events({agent}).events).toMatchObject([{title:"Original",received:at,kind:"reminder",notice:"report"}]);
});

test("same-time event pages and cursors are isolated by owner and workspace",()=>{
  using fixture = new LibraryFixture();
  const {assistant,tasks} = fixture.store;
  const agent = assistant.saveAgent(active);
  const other = assistant.saveAgent({...active,name:"Other"});
  const at = Date.now()-2000;
  for (let index=0;index<52;index++) tasks.reminders.save({agent,at,note:`Item ${index}`},at-1);
  tasks.reminders.save({agent:other,at:at+1,note:"Another agent"},at-1);
  expect(tasks.dispatch(at)).toBe(50);
  expect(tasks.dispatch(at)).toBe(2);
  const first = tasks.events({agent});
  expect(first.events).toHaveLength(50);
  expect(first.next).toBe(first.events.at(-1)!.id);
  tasks.dispatch(at+1);
  const before = tasks.events({agent:other}).events[0]!.id;
  expect(tasks.events({agent,before}).events).toEqual([]);
  expect(tasks.events({agent,before:"missing"}).events).toEqual([]);
  expect(()=>tasks.events({agent,filter:"constructor" as never})).toThrow();
  const older = tasks.events({agent,before:first.next});
  expect(older.next).toBeUndefined();
  expect(new Set([...first.events,...older.events].map(event=>event.id)).size).toBe(52);
  fixture.store.close();
  const db = new Database(join(fixture.root,databaseName));
  try { expect(agentEvents(db,"another workspace",{agent}).events).toEqual([]); }
  finally { db.close(); fixture.store = new Store(fixture.root); }
});

test("timer and run-now arrivals survive edits and restart",()=>{
  using fixture = new LibraryFixture();
  const agent = fixture.store.assistant.saveAgent(active);
  const now = Date.now()-1000;
  const id = fixture.store.tasks.schedule({...timer,agent},now-900_000);
  fixture.store.tasks.changeSchedule({agent,id,action:"run"});
  const {tasks} = fixture.reopen();
  expect(tasks.events({agent}).events).toMatchObject([{kind:"run"}]);
  expect(tasks.inbox(agent).tasks).toHaveLength(1);
  expect(tasks.dispatch(now)).toBe(1);
  tasks.changeSchedule({agent,id,action:"run"});
  tasks.schedule({...timer,agent,id,prompt:"New"});
  tasks.changeSchedule({agent,id,action:"delete"});
  expect(tasks.events({agent,filter:"schedules"}).events).toMatchObject([
    {kind:"run",title:timer.prompt,status:"cancelled"}, {kind:"run",title:timer.prompt,status:"cancelled"},
    {kind:"timer",title:timer.prompt,status:"cancelled"},
  ]);
  expect(tasks.events({agent,filter:"meetings"}).events).toEqual([]);
});

test("duplicate recording callbacks do not create extra events and both views show the same wait reason",async()=>{
  using fixture = new LibraryFixture();
  const {id:meeting,store} = fixture;
  const agent = store.assistant.saveAgent(active);
  const recording=microphoneAudio(store,meeting);
  const api = new Automation(store,{complete:async()=>""},()=>"recording",()=>{},()=>{}).requests();
  const now = Date.now();
  for (const trigger of ["started","finished"] as const) {
    store.tasks.schedule({agent,minutes:0,trigger,prompt:trigger});
    if (trigger==="started") store.recordings.started(recording,now-1);
    else store.recordings.finish(recording,"finished");
    for (let index=0;index<2;index++) store.tasks.recordings.drain();
  }
  const page = await api.agentEvents({agent,filter:"meetings"});
  expect(page.events).toMatchObject([{kind:"finished",waiting:true},{kind:"started",waitingForRecording:true}]);
  const id = store.tasks.inbox(agent).schedules[1]!.id;
  store.tasks.changeSchedule({agent,id,action:"pause"});
  expect(store.tasks.events({agent}).events[0]?.hold).toBe("paused");
});

test("quiet rolling reviews keep only the event, not a task or unread notification",()=>{
  using fixture = new LibraryFixture();
  const {assistant,tasks} = fixture.store;
  const agent = assistant.saveAgent(active);
  const id = tasks.schedule({agent,trigger:"rollingReview",prompt:"Act only on changes",minutes:540});
  const due = tasks.findSchedule(agent,id).due!;
  expect(tasks.dispatch(due)).toBe(1);
  const task = tasks.claim()!;
  tasks.finish(task,{silent:true});
  expect(tasks.events({agent}).events).toMatchObject([{id:task.id,kind:"rollingReview",title:null,status:null}]);
  expect(tasks.inbox(agent).tasks).toEqual([]);
  expect(tasks.counts().total).toBe(0);
});

test("a pending automation survives event expiry without appearing as a signal to close",()=>{
  using fixture=new LibraryFixture();
  const agent=fixture.store.assistant.saveAgent(active);
  const at=Date.now()-32*day;
  fixture.store.tasks.reminders.save({agent,at,note:"Still needed"},at-1);
  expect(fixture.store.tasks.dispatch(at)).toBe(1);
  const {tasks}=fixture.reopen();
  expect(tasks.dispatch(Date.now())).toBe(0);
  const [event]=tasks.events({agent,filter:"schedules"}).events;
  expect(event).toMatchObject({status:"pending",kind:"reminder",pendingSignal:false});
  const task=tasks.claim()!;
  expect(task.id).toBe(event!.id);
  expect(tasks.events({agent}).events).toMatchObject([{status:"running",pendingSignal:false}]);
  tasks.finish(task,{body:"Done"});
  expect(tasks.claim()).toBeNull();
});

test("event insertion rolls back dispatch and expiry never discards the task or its conversation",()=>{
  using fixture = new LibraryFixture();
  const agent = fixture.store.assistant.saveAgent(active);
  const at = Date.now()-1000;
  fixture.store.tasks.reminders.save({agent,at,note:"Keep this"},at-1);
  const failed = editDatabase(fixture,`CREATE TRIGGER reject_event BEFORE INSERT ON agent_events BEGIN SELECT RAISE(ABORT,'failed'); END`);
  expect(()=>failed.tasks.dispatch(at)).toThrow("failed");
  expect(failed.tasks.inbox(agent).tasks).toEqual([]);
  expect(failed.tasks.reminders.list(agent)).toHaveLength(1);
  const {tasks} = editDatabase(fixture,"DROP TRIGGER reject_event");
  expect(tasks.dispatch(at)).toBe(1);
  tasks.finish(tasks.claim()!,{body:"Retained"});
  tasks.dispatch(at+30*day);
  expect(tasks.events({agent}).events).toHaveLength(1);
  tasks.dispatch(at+31*day);
  expect(tasks.events({agent}).events).toEqual([]);
  expect(fixture.reopen().tasks.inbox(agent).tasks).toMatchObject([{prompt:"Keep this",preview:"Retained",seen:false}]);
});

test("event filters and earlier pages participate in navigation and agent removal",()=>{
  const all = {page:"ai",section:"events",agent:"A"} as const;
  const meetings = {...all,filter:"meetings"} as const;
  const older = {...meetings,before:"cursor"};
  const start = remember({back:[],forward:[]},all,meetings);
  expect(remember(start,all,{...all,filter:"all"})).toBe(start);
  const history = remember(start,meetings,older);
  expect(history.back).toEqual([all,meetings]);
  const back = remember(history,older,meetings,"back");
  expect(back.forward).toEqual([older]);
  expect(withoutAgent(back,all.agent)).toEqual({back:[],forward:[]});
});
