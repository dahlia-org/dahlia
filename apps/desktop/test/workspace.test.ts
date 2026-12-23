import { expect, test } from "bun:test";
import { Meetings } from "../src/main/meetings";
import { workspaceRequests } from "../src/main/workspace";
import { libraryRequests } from "../src/main/library";
import { Media } from "../src/platform/media";
import { Store } from "../src/storage/store";
import { affectedMeeting, affectsConversation, latestRequest, observeWorkspace } from "../src/ui/workspace-changes";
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
      state: () => ({generating:undefined, generationRunId:undefined, creatingCanvasThread:undefined}),
      summaryActivity: () => ({summaries:[{id,runId:"single",batch:false,stage:"writing"}], batch:{
        runId:"batch", total:1, saved:0, status:"finished", failures:[{id:other,message:"test"}],
      }}),
    }, {state: () => ({})});
    const reads: (string | undefined)[] = [];
    const details = store.details.bind(store);
    store.details = key => { reads.push(key); return details(key); };
    store.library.search = () => { throw new Error("unexpected list read"); };
    expect(await api.workspaceId({})).toBe(store.workspace);
    expect((await api.overview({})).projects).toEqual([]);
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
  expect(affectedMeeting({kind:"playback",id:"one"})).toBeUndefined();
});

test("stale successes and errors cannot overwrite another selection or a newer read", async () => {
  const request = latestRequest();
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
    await api.organize({id,projects:[project]});
    await api.saveDocument({id,kind:"summary",base:null,body:"summary"});
    expect(() => api.saveDocument({id,kind:"summary",base:null,body:"stale"})).toThrow();
    expect(events).toEqual([{kind:"projects"},{kind:"meeting",id},{kind:"content",id}]);
  } finally { store.close(); }
});
