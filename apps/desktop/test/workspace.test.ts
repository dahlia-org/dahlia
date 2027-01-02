import { expect, test } from "bun:test";
import { Meetings } from "../src/main/meetings";
import { workspaceRequests } from "../src/main/workspace";
import { libraryRequests } from "../src/main/library";
import { Media } from "../src/platform/media";
import { Store } from "../src/storage/store";
import { createLatestRequest } from "../src/ui/latest-request";
import { affectedMeeting, affectsConversation, observeWorkspace } from "../src/ui/workspace-changes";
import type { WorkspaceChange } from "../src/contract/workspace";
import { createMeeting, temporaryDirectories } from "./fixtures/meetings";

const temporaryDirectory = temporaryDirectories();

test("workspace, execution state and one meeting never fetch the sidebar list or unrelated details", async () => {
  const store = new Store(temporaryDirectory());
  try {
    const id = createMeeting(store, "First");
    const other = createMeeting(store, "Second");
    const meetings = new Meetings(store, new Media("unused"), () => {});
    const api = workspaceRequests(store, meetings, {
      canvasDestination:undefined,
      state: () => ({generating:undefined, generationRunId:undefined, creatingCanvasThread:undefined}),
      summaryActivity: () => ({summaries:[{id,runId:"single",batch:false,stage:"writing"}], batch:{
        runId:"batch", total:1, saved:0, status:"finished", failures:[{id:other,message:"test"}],
      }}),
    }, {state: () => ({})}, {resolve:async()=>{throw new Error("unexpected event")}});
    const reads: (string | undefined)[] = [];
    const details = store.details.bind(store);
    store.details = key => { reads.push(key); return details(key); };
    store.library.search = () => { throw new Error("unexpected list read"); };
    expect(await api.workspaceId({})).toBe(store.workspace);
    expect((await api.overview({})).projects).toEqual([]);
    store.preferences.save({...store.preferences.read(),provider:"fixture",model:"chat"});
    expect((await api.overview({})).generation).toMatchObject({chatConfigured:true,summaryConfigured:false});
    store.preferences.save({...store.preferences.read(),summaryProvider:"fixture",summaryModel:"summary"});
    expect((await api.overview({})).generation.summaryConfigured).toBe(true);
    expect((await api.activity({})).titles).toEqual({[id]:"First",[other]:"Second"});
    expect(reads).toEqual([]);
    store.library.projects = () => { throw new Error("unexpected project read"); };
    expect((await api.meeting({id})).meeting?.title).toBe("First");
    expect(reads).toEqual([id]);
  } finally { store.close(); }
});

test("changes identify only the owning meeting, agent or conversation, including IDs shared across scopes", () => {
  const events = new EventTarget();
  const changes: WorkspaceChange[] = [];
  const stop = observeWorkspace(events, change => changes.push(change));
  const send = (detail: WorkspaceChange) => events.dispatchEvent(new CustomEvent("changed", {detail}));
  send({kind:"conversation",target:{scope:"agent",id:"one"}});
  send({kind:"agents",id:"one"});
  send({kind:"projects"});
  send({kind:"recordingStatus",id:"two"});
  send({kind:"canvas",id:"one"});
  send({kind:"conversation",target:{id:"one"}});
  stop();
  send({kind:"meeting",id:"one"});
  expect(changes.map(affectedMeeting)).toEqual([undefined,undefined,undefined,"two","one",undefined]);
  expect(changes.map(change => affectsConversation(change,{id:"one"}))).toEqual([false,false,false,false,true,true]);
  expect(changes.map(change => affectsConversation(change,{id:"one",scope:"agent"}))).toEqual([true,true,false,false,false,false]);
});

test("stale successes and errors cannot overwrite another selection or a newer read", async () => {
  const request = createLatestRequest();
  const slow = Promise.withResolvers<string>();
  const failed = Promise.withResolvers<string>();
  const results: unknown[] = [];
  const receive = (value: unknown) => results.push(value);
  const first = request.run(() => slow.promise, receive, receive);
  const second = request.run(() => failed.promise, receive, receive);
  await request.run(async () => "new", receive, receive);
  slow.resolve("old");
  failed.reject(new Error("old error"));
  await Promise.all([first, second]);
  const closing = request.run(async () => "closed", receive, receive);
  request.cancel();
  await closing;
  expect(results).toEqual(["new"]);
});

test("library mutations notify only after a successful save and identify the affected projection", async () => {
  const store = new Store(temporaryDirectory());
  try {
    const id = createMeeting(store, "First");
    const events: WorkspaceChange[] = [];
    const api = libraryRequests(store,new Meetings(store,new Media("unused"),()=>{}), change => events.push(change));
    const project = await api.project({name:"Notes",instructions:""});
    await api.organize({id,projectId: project});
    await api.saveDocument({id,kind:"summary",base:null,body:"summary"});
    expect(() => api.saveDocument({id,kind:"summary",base:null,body:"stale"})).toThrow();
    expect(events).toEqual([{kind:"projects"},{kind:"meeting",id},{kind:"content",id}]);
  } finally { store.close(); }
});

test("opening a calendar occurrence stays transient until edited and reopens the linked meeting", async()=>{
  const store = new Store(temporaryDirectory());
  try {
    const meetings = new Meetings(store,new Media("unused"),()=>{});
    const occurrence = {event:"weekly",start:Date.now()+60000};
    const item = {...occurrence,series:"series",end:occurrence.start+3600000,title:"定例",participants:"A、B",url:""};
    const first=Promise.withResolvers<typeof item>();
    let delayed=true;
    const api = workspaceRequests(store,meetings,{
      canvasDestination:undefined,
      state:()=>({generating:undefined,generationRunId:undefined,creatingCanvasThread:undefined}),
      summaryActivity:()=>({summaries:[],batch:undefined}),
    },{state:()=>({})},{resolve:async()=>delayed ? first.promise : item});
    const obsolete=api.draft({occurrence});
    const local=await api.draft({});
    delayed=false;first.resolve(item);
    await expect(Promise.resolve(obsolete)).rejects.toThrow();
    expect(meetings.detail(local.meeting!.id).meeting?.id).toBe(local.meeting!.id);
    const draft = await api.draft({occurrence});
    expect(draft.draftEvent).toEqual({...occurrence,participants:"A\nB"});
    expect(draft.meeting).toMatchObject({title:"定例",created:occurrence.start,note:""});
    expect(store.details(draft.meeting!.id).meeting).toBeNull();
    expect(store.library.linkedMeeting(item)).toBeUndefined();
    const id = draft.meeting!.id;
    meetings.edit({id,title:"定例",note:"準備",only:"note"});
    const reopened = await api.draft({occurrence});
    expect(reopened.meeting).toMatchObject({id,note:"準備"});
    expect(reopened.metadata?.event).toMatchObject(occurrence);
    expect(reopened.metadata?.participants).toBe("A\nB");
    expect(reopened.draftEvent).toBeUndefined();
    const sibling={...occurrence,start:occurrence.start+86400000};
    store.library.reserve(occurrence,true);
    store.library.reserve(sibling,true);
    store.beginRecording(id);
    expect(store.library.reservations()).toEqual([{...sibling,provider:"mac"}]);
    expect(store.library.search({query:"定例"}).items).toHaveLength(1);
  } finally {store.close();}
});
