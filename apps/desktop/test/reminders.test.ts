import { expect, test } from "bun:test";
import { Automation } from "../src/main/automation";
import { conversation, initial } from "./fixtures/agent-conversation";
import { automaticModel, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const draft = {at:Date.UTC(2099,1,3,12),note:"Follow up"};
const request = {at:"2099-02-03T21:00:00+09:00",note:draft.note};

test("changing a reminder replaces its identity, preserves other agents and never schedules it twice",()=>{
  using fixture = new LibraryFixture();
  const {assistant,tasks} = fixture.store;
  const agent = assistant.saveAgent(initial);
  const other = assistant.saveAgent({...initial,name:"Other"});
  const service = tasks.reminders;
  const id = service.save({agent,...draft});
  expect(service.save({agent,...draft,note:` ${draft.note} `})).toBe(id);
  const second = service.save({agent:other,...draft});
  expect(()=>service.save({agent:other,...draft,replace:id})).toThrow();
  expect(()=>service.cancel(agent,[id,second])).toThrow();
  expect(tasks.inbox(agent).reminders).toEqual([{id,...draft,homeContext:1}]);
  const next = service.save({agent,...draft,replace:id,note:"Updated"});
  expect(next).not.toBe(id);
  expect(()=>service.cancel(agent,[id])).toThrow();
  expect(()=>service.save({agent,...draft,replace:id,note:"Stale"})).toThrow();
  expect(tasks.inbox(other).reminders).toEqual([{id:second,...draft,homeContext:1}]);
  expect(tasks.inbox().reminders).toEqual([]);
  expect(tasks.inbox(agent).schedules).toEqual([]);
  expect(tasks.dispatch(draft.at)).toBe(0);
  const reopened = fixture.reopen();
  reopened.assistant.saveAgent({...reopened.assistant.agent(agent),paused:false});
  expect(reopened.tasks.dispatch(draft.at+1000)).toBe(1);
  expect(fixture.reopen().tasks.dispatch(draft.at+2000)).toBe(0);
  expect(fixture.store.tasks.inbox(agent).tasks).toMatchObject([{status:"pending",prompt:"Updated",searchGrant:null}]);
  expect(fixture.store.tasks.inbox(agent).reminders).toEqual([]);
  expect(fixture.store.tasks.inbox(other).reminders).toHaveLength(1);
});

test("the reminder and task queue commit together, then wait for recording to stop and send only the note",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  configureModel(store);
  const agent = store.assistant.saveAgent({...initial,...automaticModel,paused:false,dreaming:false});
  let recording = true;
  const sent:unknown[] = [];
  const service = new Automation(store,{complete:async({prompt,tools})=>{
    sent.push({input:JSON.parse(prompt),tools:tools?.definitions.map(tool=>tool.name)});
    return "Done";
  }},()=>recording ? "recording" : "idle",()=>{},()=>{});
  const api = service.requests();
  const id = await api.saveReminder({agent,...draft});
  expect(()=>store.tasks.reminders.dispatch(draft.at,()=>{throw new Error("Busy");})).toThrow();
  expect(store.tasks.reminders.get(agent,id)).toEqual({id,...draft,homeContext:1});
  await service.tick(draft.at-1);
  expect(store.tasks.inbox(agent).tasks).toEqual([]);
  await service.tick(draft.at);
  expect(store.tasks.inbox(agent).tasks).toMatchObject([{status:"pending"}]);
  expect(sent).toEqual([]);
  expect(()=>api.cancelReminder({agent,id})).toThrow();
  recording = false;
  await service.tick(draft.at+5000);
  await service.tick(draft.at+10000);
  expect(sent).toEqual([{input:{request:draft.note},tools:["dahlia_guide"]}]);
  expect(store.tasks.inbox(agent).tasks).toMatchObject([{status:"completed",preview:"Done",seen:false}]);
});

test("chat shows the effective time, asks before sharing notes or cancelling, and rejects stale approvals",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {id,tools,decide,review,approve,finish} = await conversation(store);
  const pending = tools.execute("remind",request);
  expect(await review()).toMatchObject({kind:"reminders",paused:true,action:"create",items:[draft]});
  expect(store.tasks.reminders.list(id)).toEqual([]);
  await decide((await review())!.id);
  const receipt = JSON.parse(await pending);
  expect(receipt).toMatchObject({at:new Date(draft.at).toISOString(),success:true,agent_paused:true});
  expect(await approve("inbox_read",{})).toMatchObject({events:[{event_id:receipt.event_id,note:draft.note,at:receipt.at}],next_offset:null});
  const stale = tools.execute("event_close",{event_ids:[receipt.event_id]});
  const changed = store.tasks.reminders.save({agent:id,...draft,replace:receipt.event_id,note:"Updated"});
  await decide((await review())!.id);
  await expect(Promise.resolve(stale)).rejects.toThrow();
  const close = tools.execute("event_close",{event_ids:[changed]});
  expect(await review()).toMatchObject({action:"cancel",items:[{id:changed,note:"Updated"}]});
  expect(store.tasks.reminders.list(id)).toHaveLength(1);
  await decide((await review())!.id);
  expect(JSON.parse(await close).closed).toEqual([changed]);
  expect(store.tasks.reminders.list(id)).toEqual([]);
  await finish();
});

test("ambiguous, impossible, past and oversize chat reminders are refused before review",async()=>{
  using fixture = new LibraryFixture();
  const {tools,review,finish} = await conversation(fixture.store);
  for (const invalid of [{at:"2099-02-30T01:00:00Z"},{at:"2099-02-03T12:00:00"},{at:"1990-01-01T00:00:00Z"},
    {at:"2099-02-03T24:00:00Z"},{note:"   "},{note:"🙂".repeat(501)},{note:"\0"}]) {
    await expect(Promise.resolve(tools.execute("remind",{...request,...invalid}))).rejects.toThrow();
    expect(await review()).toBeUndefined();
  }
  await finish();
});
