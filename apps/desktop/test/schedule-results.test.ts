import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { agentEvents, expireAgentEvents } from "../src/storage/agent-events";
import { databaseName, Store } from "../src/storage/store";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const active={...initial,paused:false,dreaming:false};
const day=86_400_000;

function withDatabase<T>(fixture:LibraryFixture,use:(db:Database)=>T) {
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  try { return use(db); } finally { db.close(); fixture.store=new Store(fixture.root); }
}

function runSchedule(fixture:LibraryFixture,body:string) {
  const {assistant,tasks}=fixture.store;
  const agent=assistant.saveAgent({...active,unattended:{expected:null,choice:{provider:"test",model:"test"}}});
  const id=tasks.schedule({agent,trigger:"interval",minutes:15,prompt:"Check the backlog"});
  tasks.changeSchedule({agent,id,action:"run"});
  const task=tasks.claim()!;
  expect(tasks.finish(task,{body,kind:"report"})).toBe(true);
  return {agent,task:task.id,now:Date.now()};
}

function scheduledSuggestion(fixture:LibraryFixture,body:string) {
  const run=runSchedule(fixture,body);
  withDatabase(fixture,db=>{
    db.run("UPDATE tasks SET notice='suggestion',seen=0,placement='active' WHERE id=?",[run.task]);
    db.run("INSERT INTO schedule_results(task,occurred) VALUES (?,?)",[run.task,run.now]);
  });
  return run;
}

test("a scheduled run finishes as an ordinary task, not an inbox event",()=>{
  using fixture=new LibraryFixture();
  const {agent,task}=runSchedule(fixture,"Three tickets need owners.");
  const {tasks}=fixture.store;
  expect(tasks.signals.list(agent,0,10)).toEqual([]);
  expect(tasks.inbox(agent).tasks).toMatchObject([{id:task,status:"completed",notice:"report"}]);
  withDatabase(fixture,db=>expect(db.query("SELECT count(*) AS n FROM schedule_results").get()).toEqual({n:0}));
});

test("a recorded inbox scheduled result is an incoming signal until closed, scoped to its agent",()=>{
  using fixture=new LibraryFixture();
  const {agent,task,now}=scheduledSuggestion(fixture,"Three tickets need owners.");
  const other=fixture.store.assistant.saveAgent({...active,name:"Other"});
  const {signals}=fixture.store.tasks;
  const [event]=signals.list(agent,0,10);
  expect({...event}).toMatchObject({id:task,kind:"incoming",at:expect.any(Number),note:"Three tickets need owners.",task,topic:null,reference:null});
  expect(signals.list(agent,0,10,false)).toEqual([]);
  expect(signals.due(now)).toEqual([{agent,count:1,incoming:1}]);
  expect(signals.list(other,0,10)).toEqual([]);
  expect(()=>signals.select(other,[task])).toThrow("Event unavailable");
  expect(fixture.store.tasks.events({agent}).events).toMatchObject([{id:task,kind:"run",status:"completed",notice:"suggestion",handled:null}]);

  signals.close(agent,[event!]);
  expect(signals.list(agent,0,10)).toEqual([]);
  expect(signals.due(Date.now())).toEqual([]);
  expect(()=>signals.close(agent,[event!])).toThrow("Event unavailable");
  expect(fixture.reopen().tasks.events({agent}).events[0]!.handled).toBeNumber();
});

test("a pending scheduled result keeps its timeline event past retention; a handled one expires",()=>{
  using fixture=new LibraryFixture();
  const {agent,task,now}=scheduledSuggestion(fixture,"Renew the certificate.");
  const later=now+40*day;
  const {workspace}=fixture.store;
  withDatabase(fixture,db=>{
    expireAgentEvents(db,later);
    expect(agentEvents(db,workspace,{agent},later).events).toMatchObject([{id:task,handled:null}]);
  });
  const [event]=fixture.store.tasks.signals.list(agent,0,10);
  fixture.store.tasks.signals.close(agent,[event!]);
  withDatabase(fixture,db=>{
    expireAgentEvents(db,later);
    expect(agentEvents(db,workspace,{agent},later).events).toEqual([]);
  });
});

test("attaching a scheduled result carries it into the manual run as a validated incoming event",()=>{
  using fixture=new LibraryFixture();
  const note="A".repeat(520)+" Important deadline tomorrow.";
  const {agent}=scheduledSuggestion(fixture,note);
  const {tasks}=fixture.store;
  const [event]=tasks.signals.list(agent,0,10);
  if (event?.kind!=="incoming") throw new Error("missing incoming signal");
  const manual=tasks.assign({agent,prompt:"Handle the result"});
  tasks.signals.attach(agent,manual,[event]);
  expect(tasks.signals.list(agent,0,10)).toEqual([]);
  const run=tasks.claim()!;
  expect(run.id).toBe(manual);
  expect(tasks.signals.forRun(run)).toMatchObject([{kind:"incoming",note,topic:null,reference:null}]);
});

test("dismissing the suggestion removes the scheduled result from the inbox",()=>{
  using fixture=new LibraryFixture();
  const {agent,task}=scheduledSuggestion(fixture,"Close stale branches.");
  const {tasks}=fixture.store;
  const {revision}=tasks.inbox(agent,undefined,undefined,task).tasks[0]!;
  tasks.reply({agent,id:task,revision,action:"dismiss"});
  expect(tasks.signals.list(agent,0,10)).toEqual([]);
});

test("accepting a scheduled result never makes the original event pending again",()=>{
  using fixture=new LibraryFixture();
  const {agent,task,now}=scheduledSuggestion(fixture,"Original");
  const {tasks,workspace}=fixture.store;
  const {revision}=tasks.inbox(agent,undefined,undefined,task).tasks[0]!;
  tasks.reply({agent,id:task,revision,action:"accept"});
  tasks.finish(tasks.claim()!,{kind:"suggestion",body:"Follow-up"});
  expect(tasks.signals.due(Date.now())).toEqual([]);
  expect(tasks.signals.list(agent,0,10)).toEqual([]);
  withDatabase(fixture,db=>{
    expireAgentEvents(db,now+40*day);
    expect(agentEvents(db,workspace,{agent},now+40*day).events).toEqual([]);
  });
});
