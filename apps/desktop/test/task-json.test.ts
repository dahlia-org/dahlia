import { describe, expect, test } from "bun:test";
import { Automation } from "../src/main/automation";
import { initial } from "./fixtures/agent-conversation";
import { configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { normalizeDestination } from "../src/contract/intake";
import { storedOptions } from "../src/storage/inbox-items";
import { storedEvents } from "../src/storage/inbox-signals";
import { readSearchGrant } from "../src/storage/worker-tools";
import { checkToolPreview } from "../src/storage/intake-tool-details";

test("a corrupt queued event fails only its run and the next task still executes",async()=>{
  using fixture=new LibraryFixture();
  const db=fixture.store["db"];
  const {store}=fixture;
  const {tasks}=store;
  configureModel(store);
  const agent=store.assistant.saveAgent({...initial,paused:false,dreaming:false});
  const id=tasks.assign({agent,prompt:"Start"});
  const task=tasks.claim()!;
  tasks.followUps.add({agent,id,revision:task.revision,prompt:"Next",destination:tasks.models.manual()});
  db.run("UPDATE worker_queue SET events='{}' WHERE task=?",[id]);
  tasks.finish(task,{body:"Done"});
  let calls=0;
  const runner=new Automation(store,{async complete(){ calls++; return "Done"; }},()=>"idle",()=>{},()=>{});
  await runner.tick();
  expect(tasks.inbox(agent).tasks[0]).toMatchObject({id,status:"failed",error:"Error: Invalid task events"});
  expect(calls).toBe(0);
  tasks.assign({agent,prompt:"Independent"});
  await runner.tick();
  expect(calls).toBe(1);
});

test("invalid search grants and answer options do not hide unrelated inbox rows",async()=>{
  using fixture=new LibraryFixture();
  const db=fixture.store["db"];
  const {store}=fixture;
  const {tasks}=store;
  configureModel(store);
  const agent=store.assistant.saveAgent({...initial,paused:false,dreaming:false});
  const id=tasks.assign({agent,prompt:"Find"});
  db.run("UPDATE tasks SET searchGrant='[]' WHERE id=?",[id]);
  tasks.assign({agent,prompt:"Other"});
  const page=tasks.inbox(agent).tasks;
  expect(page).toHaveLength(2);
  expect(page.find(row=>row.id===id)?.searchGrant).toBeNull();
  let calls=0;
  await new Automation(store,{async complete(){ calls++; return "Unexpected"; }},()=>"idle",()=>{},()=>{}).tick();
  expect(calls).toBe(0);
  expect(tasks.inbox(agent).tasks.find(row=>row.id===id)?.status).toBe("failed");
  const question={kind:"question" as const,title:"When?",body:"",options:["Today"],recommended:0};
  const bad=tasks.items.create(agent,"first",question,null,1);
  tasks.items.create(agent,"second",question,null,2);
  db.run("UPDATE agent_items SET options='[1]' WHERE id=?",[bad.item_id]);
  expect(tasks.items.list({resolved:false}).items).toMatchObject([question,{id:bad.item_id,options:[],recommended:null}]);
});

describe("stored task JSON", () => {
  test("inbox options must be a bounded string array", () => {
    expect(storedOptions('["a","b"]')).toEqual(["a","b"]);
    for (const raw of ['{"a":1}','[1]','["1","2","3","4","5","6"]','null']) expect(() => storedOptions(raw)).toThrow();
  });

  test("task event inputs must be known event objects", () => {
    const event = {kind:"incoming",at:"2026-01-01T00:00:00.000Z",note:"n",topic:null,reference:null};
    expect(storedEvents(JSON.stringify([event])) as unknown).toEqual([event]);
    for (const raw of ['{}','[null]','[{"kind":"reminder","at":"x","note":"n"}]','[{"kind":"reply","at":1,"note":"n"}]']) expect(() => storedEvents(raw)).toThrow();
  });

  test("intake run destinations reuse the intake model check", () => {
    expect(normalizeDestination({provider:"p",model:"m"})).toEqual({provider:"p",model:"m",thinking:undefined});
    for (const value of [null,{provider:"p"},{provider:"p",model:"m",thinking:"nope"}]) expect(() => normalizeDestination(value as never)).toThrow();
  });
});


test("corrupt grants cannot grant a subset of meeting permissions",()=>{
  expect(readSearchGrant('["get_meetings"]')).toEqual(["get_meetings"]);
  for (const raw of ["[]",'["get_meetings",3]','["get_meetings","unknown"]','["query_projects","query_projects"]']) {
    expect(()=>readSearchGrant(raw)).toThrow();
  }
});

test("task inputs validate the payload for their event kind",()=>{
  const incoming={kind:"incoming",at:new Date(0).toISOString(),note:"n",topic:null,reference:null};
  for (const invalid of [{...incoming,topic:1},{...incoming,kind:"meeting.ended"},{...incoming,kind:"reply"},{...incoming,at:"bad"}]) {
    expect(()=>storedEvents(JSON.stringify([invalid]))).toThrow();
  }
});

test("only explicitly truncated tool previews allow incomplete JSON",()=>{
  expect(()=>checkToolPreview("{",1)).not.toThrow();
  expect(()=>checkToolPreview("{",0)).toThrow();
  expect(()=>checkToolPreview(null,1)).toThrow();
  expect(()=>checkToolPreview("[]",2)).toThrow();
});
