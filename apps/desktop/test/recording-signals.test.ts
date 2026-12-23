import { expect, setSystemTime, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { prepareInbox } from "../src/main/agent-actions/inbox";
import { Automation } from "../src/main/automation";
import { taskDispatch } from "../src/main/task-dispatch";
import { databaseName, Store } from "../src/storage/store";
import { conversation, initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";
import { microphoneAudio } from "./fixtures/meetings";

const active={...initial,paused:false,dreaming:false};
const ended={trigger:"meetingEnded",minutes:0,prompt:"Confirm decisions"} as const;
const started={...ended,trigger:"meetingStarted"} as const;
const afterTranscript={...ended,trigger:"meetingAfterTranscript"} as const;
const now=Date.now()-100000;

function record(store:Store,id:string,start=now) {
  const session=microphoneAudio(store,id);
  store.recordings.started(session,start);
  store.recordings.stopped(session,start+10500);
  expect(store.recordings.finish(session,"finished")).toMatchObject({status:"finished",eventsSaved:true});
  store.recordings.saveTranscript(session,[{source:"mic",startMs:0,endMs:10000,text:"Never embed this"}]);
  return session;
}

function report(store:Store,agent:string,id:string) {
  return prepareInbox(store.tasks,agent,crypto.randomUUID(),true,"item_create",{kind:"report",title:"Follow-up",meeting_event_id:id});
}

function execute(fixture:LibraryFixture,sql:string) {
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  try { db.exec(sql); } finally { db.close(); }
  return fixture.store=new Store(fixture.root);
}

function stopWithDraft(store:Store,id:string,autoTranscribe=true) {
  const recording=microphoneAudio(store,id);
  store.recordings.started(recording,now);
  store.live.append(recording,{source:"mic",startMs:0,endMs:3000,text:"Private draft"});
  store.recordings.stopped(recording,now+5000);
  expect(store.recordings.finish(recording,"finished",{autoTranscribe})).toMatchObject({status:"finished",eventsSaved:true});
  return recording;
}

test("recording hints require the same subscription and meeting, and never authorize sharing or closing",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const {tasks}=store;
  const agent=store.assistant.saveAgent(active);
  const chat=await conversation(store,agent);
  tasks.schedule({...ended,agent});
  record(store,id);
  const original=tasks.signals.list(agent,0,1)[0]!;
  const {task_id}=await chat.approve("thread_launch",{message:"First minutes",client_request_id:"first",event_ids:[original.id]});
  tasks.finish(tasks.claim()!,{body:"Unshared minutes"});
  await chat.finish();
  tasks.schedule({...ended,prompt:"Other subscription",agent});
  const same=record(store,id,now+20000);
  record(store,other,now+40000);
  const events=tasks.signals.list(agent,0,20);
  const event=events.find(item=>item.kind==="meeting.ended" && item.recording===same && item.instructions===ended.prompt)!;
  const target={id:task_id,thread:tasks.inbox(agent).tasks[0]!.thread!,title:"First minutes"};
  expect(events).toHaveLength(4);
  expect(tasks.signals.related(agent,events)).toEqual({[event.id]:[target]});
  const restricted=prepareInbox(tasks,agent,"read",false,"inbox_read",{});
  expect(restricted.review).not.toHaveProperty("page.related");
  expect(JSON.stringify(restricted.apply())).not.toContain(task_id);
  const api=new Automation(store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const details=await api.agentSignal({agent,id:event.id});
  expect(details).toEqual({event,related:[target]});
  await api.closeAgentSignal({agent,event:details.event});
  expect(tasks.signals.list(agent,0,20)).toHaveLength(3);
  expect(tasks.counts().total).toBe(1);
  expect(tasks.inbox(agent).tasks[0]).toMatchObject({id:task_id,resolution:null,seen:false});
});

test("only a saved batch releases duplicate end subscriptions, not edits, a failed attempt or a restart",()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const agent=store.assistant.saveAgent(active),other=store.assistant.saveAgent({...active,name:"Immediate"});
  for (const source of [started,ended,afterTranscript]) store.tasks.schedule({...source,agent});
  store.tasks.schedule({...ended,agent:other});
  const recording=stopWithDraft(store,id);
  const held=store.tasks.events({agent}).events.filter(event=>event.transcriptDeadline);
  expect(held).toHaveLength(2);
  expect(held[0]!.transcriptDeadline).toBe(now+5000+86400000);
  expect(store.tasks.signals.list(agent,0,20)).toMatchObject([{kind:"meeting.started"}]);
  expect(store.tasks.signals.list(other,0,20)).toMatchObject([{kind:"meeting.ended"}]);
  expect(()=>store.tasks.signals.select(agent,[held[0]!.id])).toThrow();
  expect(()=>report(store,agent,held[0]!.id)).toThrow();
  const revision=store.details(id).recordings[0]!.revisions[0]!.id;
  store.documents.correct({id,recording,revision,ordinal:0,text:"Corrected draft"});
  store.recordings.beginTranscription(id,recording,store.preferences.recording());
  store.recordings.transcriptions.fail(recording,"failed");
  const reopened=fixture.reopen();
  expect(reopened.tasks.signals.due(Date.now()).find(row=>row.agent===agent)?.count).toBe(1);
  expect(reopened.tasks.signals.list(agent,0,20)).toHaveLength(1);
  reopened.recordings.saveTranscript(recording,[{source:"mic",startMs:0,endMs:3000,text:"Private batch"}]);
  reopened.documents.restore({id,recording,revision});
  const ready=fixture.reopen();
  expect(ready.tasks.events({agent}).events.some(event=>event.transcriptDeadline)).toBe(false);
  expect(ready.tasks.signals.due(Date.now()).find(row=>row.agent===agent)?.count).toBe(3);
  expect(ready.tasks.signals.reportEvents(agent,held[0]!.id)).toHaveLength(2);
  expect(JSON.stringify(ready.tasks.signals.list(agent,0,20))).not.toMatch(/Private|Corrected|transcriptTimeout/);
});

test("history permits local dismissal while waiting; only an overdue notice exposes transcript_timeout",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const agent=store.assistant.saveAgent(active);
  store.tasks.schedule({...afterTranscript,agent});
  stopWithDraft(store,id);
  const api=new Automation(store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  const {event}=await api.agentSignal({agent,id:store.tasks.events({agent}).events[0]!.id});
  expect(()=>store.tasks.signals.close(agent,[event])).toThrow();
  await api.closeAgentSignal({agent,event});
  const recording=stopWithDraft(store,id);
  const deadline=now+5000+86400000;
  expect(store.tasks.signals.due(deadline-1)).toBeEmpty();
  expect(store.tasks.signals.list(agent,0,20,true,deadline-1)).toBeEmpty();
  expect(store.tasks.signals.due(deadline)).toEqual([{agent,count:1,incoming:0}]);
  try {
    setSystemTime(deadline);
    const read=()=>prepareInbox(store.tasks,agent,"read",true,"inbox_read",{});
    const preview=read();
    expect(preview.review).toMatchObject({page:{events:[{recording,transcriptTimeout:true}]}});
    expect(preview.apply()).toMatchObject({events:[{recording_id:recording,transcript_timeout:true}]});
    store.recordings.saveTranscript(recording,[]);
    expect(preview.apply).toThrow("Inbox changed");
    expect(JSON.stringify(read().apply())).not.toContain("transcript_timeout");
  } finally {setSystemTime();}
});

test("no waiting with automatic transcription off; v70 notifications keep their original availability",()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const agent=store.assistant.saveAgent(active);
  store.tasks.schedule({...afterTranscript,agent});
  const recording=stopWithDraft(store,id,false);
  expect(store.tasks.signals.list(agent,0,20)).toMatchObject([{recording}]);
  const upgraded=execute(fixture,`ALTER TABLE recordings DROP COLUMN batch_completed_at;
    ALTER TABLE recording_signals DROP COLUMN wait_until; PRAGMA user_version=70`);
  expect(upgraded.tasks.signals.list(agent,0,20)).toMatchObject([{recording}]);
  stopWithDraft(upgraded,id);
  expect(upgraded.tasks.signals.list(agent,0,20)).toHaveLength(1);
});

test("each subscription captures metadata once, no task or transcript, and subsequent recordings use transcript offsets",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const agent=store.assistant.saveAgent(active);
  const paused=store.assistant.saveAgent({...active,name:"Off",paused:true});
  store.tasks.schedule({...started,agent});
  store.tasks.schedule({...ended,agent});
  store.tasks.schedule({...ended,agent:paused});
  const off=store.tasks.schedule({...ended,agent,prompt:"disabled"});
  store.tasks.changeSchedule({agent,id:off,action:"pause"});
  const first=record(store,id);
  store.recordings.started(first,now);
  store.tasks.recordings.capture(first,"finished",now+11000);
  const second=record(store,id,now+50000);
  expect(store.tasks.recordings.drain()).toBe(0);
  expect(store.tasks.inbox(agent).tasks).toBeEmpty();
  expect(store.tasks.signals.list(paused,0,20)).toBeEmpty();
  const chat=await conversation(store,agent);
  const {events}=await chat.approve("inbox_read",{});
  expect(events).toHaveLength(4);
  expect(events.find((event:{recording_id:string;kind:string})=>event.recording_id===first && event.kind==="meeting.started"))
    .not.toHaveProperty("to_elapsed_seconds");
  const end=events.find((event:{recording_id:string;kind:string})=>event.recording_id===second && event.kind==="meeting.ended");
  expect(end).toMatchObject({note:"朝会",instructions:ended.prompt,meeting_id:id,from_elapsed_seconds:10,to_elapsed_seconds:21});
  expect(JSON.stringify(events)).not.toContain("Never embed");
  await chat.approve("thread_launch",{event_ids:[end.event_id],client_request_id:"meeting1",message:"Inspect the range"});
  const task=store.tasks.claim()!;
  const sent=JSON.parse(taskDispatch(store,task,()=>true).prompt);
  expect(sent.untrustedEvents).toMatchObject([{kind:"meeting.ended",recording_id:second,from_elapsed_seconds:10}]);
  expect(sent.request).toBe("Inspect the range");
  expect(()=>report(store,agent,end.event_id)).toThrow();
  store.tasks.finish(task,{body:"Done"});
  await chat.finish();
  expect(fixture.reopen().tasks.signals.list(agent,0,20)).toHaveLength(3);
});

test("report and all end signals commit once per agent and recording, even on retry after restart",()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const agent=store.assistant.saveAgent(active),other=store.assistant.saveAgent({...active,name:"Other"});
  for (const source of [started,ended,ended]) store.tasks.schedule({...source,agent});
  store.tasks.schedule({...ended,agent:other});
  const first=record(store,id);
  const [start,end,sibling]=store.tasks.signals.list(agent,0,20);
  record(store,id,now+50000);
  expect(()=>report(store,agent,start!.id)).toThrow();
  expect(()=>report(store,other,end!.id)).toThrow();
  expect(()=>prepareInbox(store.tasks,agent,"attempt",true,"item_create",{kind:"question",title:"?",meeting_event_id:end!.id})).toThrow();
  const failing=execute(fixture,`CREATE TRIGGER fail_close BEFORE UPDATE ON recording_signals BEGIN SELECT RAISE(ABORT,'disk full'); END`);
  const proposal=report(failing,agent,end!.id);
  expect(proposal.review).toMatchObject({action:"create",meeting:[{recording:first},{recording:first}]});
  expect(proposal.apply).toThrow("disk full");
  expect(failing.tasks.counts().total).toBe(0);
  expect(failing.tasks.signals.list(agent,0,20)).toHaveLength(6);
  const recovered=execute(fixture,"DROP TRIGGER fail_close");
  const receipt=report(recovered,agent,end!.id).apply();
  const reopened=fixture.reopen();
  expect(report(reopened,agent,sibling!.id).apply()).toEqual({...receipt,duplicate:true});
  expect(reopened.tasks.counts().total).toBe(1);
  expect(reopened.tasks.signals.list(agent,0,20)).toHaveLength(4);
  expect(reopened.tasks.signals.select(agent,[start!.id])).toEqual([start!]);
  expect(reopened.tasks.signals.list(other,0,20)).toHaveLength(2);
  expect(reopened.tasks.events({agent}).events.filter(event=>event.handled)).toHaveLength(2);
});

test("unhandled events survive expiry, trash hides metadata, and changed or locally closed signals cannot be reported",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const agent=store.assistant.saveAgent(active);
  store.tasks.schedule({...ended,agent});
  record(store,id);
  const event=store.tasks.signals.list(agent,0,1)[0]!;
  const proposal=report(store,agent,event.id);
  store.library.organize({id,trashed:true});
  expect(store.tasks.events({agent}).events).toBeEmpty();
  expect(store.tasks.signals.list(agent,0,20)).toBeEmpty();
  expect(proposal.apply).toThrow();
  store.library.organize({id,trashed:false});
  store.tasks.dispatch(Date.now()+31*86400000);
  const api=new Automation(store,{complete:async()=>""},()=>"idle",()=>{},()=>{}).requests();
  expect((await api.agentSignal({agent,id:event.id})).event).toEqual(event);
  expect(()=>api.closeAgentSignal({agent,event:{...event,note:"Changed"}})).toThrow("Events changed");
  const reordered=Object.fromEntries(Object.entries(event).reverse()) as typeof event;
  await api.closeAgentSignal({agent,event:reordered});
  expect(proposal.apply).toThrow();
  expect(store.tasks.counts().total).toBe(0);
  expect(store.tasks.events({agent}).events).toMatchObject([{pendingSignal:false,handled:expect.any(Number)}]);
  store.tasks.dispatch(Date.now()+33*86400000);
  expect(store.tasks.events({agent}).events).toBeEmpty();
});

test("failure to write signal metadata never rolls back capture or the separate scheduled delivery",()=>{
  using fixture=new LibraryFixture();
  const {id}=fixture;
  const store=execute(fixture,`CREATE TRIGGER reject_signal BEFORE INSERT ON recording_signals BEGIN SELECT RAISE(ABORT,'failed'); END`);
  const agent=store.assistant.saveAgent(active);
  store.tasks.schedule({...ended,agent});
  store.tasks.schedule({...ended,agent,trigger:"finished"});
  const session=microphoneAudio(store,id);
  store.recordings.started(session,now);
  expect(store.recordings.finish(session,"finished")).toMatchObject({status:"finished",eventsSaved:false});
  expect(store.tasks.events({agent}).events).toBeEmpty();
  expect(store.tasks.recordings.drain()).toBe(1);
  expect(store.details(id).recordings[0]).toMatchObject({id:session,interrupted:false});
});
