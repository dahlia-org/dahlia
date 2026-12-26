import { Database } from "bun:sqlite";
import { expect, test } from "bun:test";
import { join } from "node:path";
import { readSkills } from "../src/storage/skills";
import { storedBinding } from "../src/storage/chat-restarts";
import { databaseName } from "../src/storage/store";
import { storedModel } from "../src/storage/thread-run-queries";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

test("stored chat JSON shapes are checked",()=>{
  expect(readSkills('["meeting-search","user:x"]')).toEqual(["meeting-search","user:x"]);
  for (const raw of ["{","{}","[1]",'["unknown"]']) expect(readSkills(raw)).toEqual([]);
  expect(storedModel('{"provider":"p","model":"m"}')).toEqual({provider:"p",model:"m"});
  for (const raw of ["{","null",'{"provider":"p"}','{"provider":"p","model":"m","thinking":"huge"}']) expect(storedModel(raw)).toBeUndefined();
});

test("malformed agent and draft JSON does not break reads",()=>{
  using fixture=new LibraryFixture();
  const id=fixture.store.assistant.saveAgent(initial);
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  db.run("UPDATE agents SET skills='{' WHERE id=?",[id]);
  db.run("INSERT INTO agent_packages VALUES(?,?,'[]','')",[id,"{"]);
  db.run("INSERT INTO draft_models SELECT workspace,'not json','p','m',NULL FROM agents WHERE id=?",[id]);
  const draft=(index:number)=>`draft:0000000${index}-0000-4000-8000-000000000000`;
  for (const address of [JSON.stringify(["agent",id,draft(1)]),JSON.stringify(["agent",id,draft(2),"extra"]),
    JSON.stringify(["agent",id,5]),`["agent", "${id}", "${draft(3)}"]`,JSON.stringify(["agent",id,"thread"])]) {
    db.run("INSERT INTO draft_models SELECT workspace,?,'p','m',NULL FROM agents WHERE id=?",[address,id]);
  }
  db.close();
  const {assistant}=fixture.reopen();
  expect(assistant.agents().map(agent=>[agent.skills,agent.bundle])).toEqual([[[],undefined]]);
  expect(assistant.agent(id).workerDenied).toBeNull();
  expect(()=>fixture.store.preferences.agentPreference(id)).toThrow("Bot の定義");
  fixture.store["db"].run("UPDATE agent_packages SET definition=? WHERE agent=?",[JSON.stringify({tools:{denied:[],workers:{denied:[]}}}),id]);
  expect(()=>fixture.store.preferences.agentPreference(id)).toThrow("Bot の定義");
  expect(assistant.agent(id).workerDenied).toBeNull();
  expect(()=>assistant.saveAgent(assistant.agent(id))).toThrow("スキル");
  expect(assistant.agentRoster()).toHaveLength(1);
  expect(assistant.modelDrafts({scope:"agent",id})).toEqual([draft(1)]);
  expect(assistant.draftModel({scope:"agent",id,thread:draft(1)})).toEqual({provider:"p",model:"m",thinking:undefined});
});

test("restart bindings keep only well-typed known fields",()=>{
  const model={provider:"p",model:"m",thinking:"high"} as const;
  const manual={target:{id:"",scope:"personal",thread:"x"},connection:"c",model:{...model,extra:1},digest:"d",other:true,
    source:{kind:"manual",fingerprint:"f",first:true,memoryRevision:2,job:"j"}};
  expect(storedBinding(JSON.stringify(manual))).toEqual({target:{id:"",scope:"personal"},connection:"c",model,digest:"d",
    source:{kind:"manual",fingerprint:"f",first:true,agentRevision:undefined,memoryRevision:2}});
  const request={target:{id:"m"},connection:"c",model:{provider:"p",model:"m"},digest:"d",source:{kind:"request",job:"j",first:true}};
  expect(storedBinding(JSON.stringify(request))).toEqual({target:{id:"m"},connection:"c",model:{provider:"p",model:"m"},digest:"d",
    source:{kind:"request",job:"j"}});
  for (const broken of ["{","null","[]",{...request,target:{id:"m",scope:"meeting"}},{...request,target:{id:1}},{...request,connection:""},
    {...request,model:{provider:"p"}},{...request,digest:7},{...request,source:{kind:"request"}},{...request,source:{kind:"other",job:"j"}},
    {...manual,source:{kind:"manual",fingerprint:"f",first:"yes"}},{...manual,source:{kind:"manual",fingerprint:"f",first:true,agentRevision:"1"}}]) {
    expect(()=>storedBinding(typeof broken==="string" ? broken : JSON.stringify(broken))).toThrow();
  }
});

test("malformed operation summaries cannot replace operation fields",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const target={scope:"agent",id:assistant.saveAgent(initial)} as const;
  const question=assistant.acceptQuestion({...target,prompt:"Question"},{});
  for (let index=0;index<3;index++) assistant.work.startOperation(question,"query_projects")!("completed");
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  const summaries=[JSON.stringify({status:"failed",name:"x",position:99,input:{a:{b:1}},output:{ok:true,n:1},excerpt:5,truncated:true,started:10}),
    "{","[1]"];
  db.run("UPDATE chat_operations SET summary=CASE position WHEN 1 THEN ? WHEN 2 THEN ? ELSE ? END",summaries);
  db.close();
  const {items}=fixture.reopen().assistant.work.page(question.thread,question.attempt);
  expect(items).toEqual([{position:1,name:"query_projects",status:"completed",output:{ok:true,n:1},truncated:true,started:10},
    {position:2,name:"query_projects",status:"completed"},{position:3,name:"query_projects",status:"completed"}]);
});

test("a queued run with an unreadable model fails instead of blocking later runs",()=>{
  using fixture=new LibraryFixture();
  const {assistant,threadRuns}=fixture.store;
  const model={provider:"fixture",model:"mock"};
  const question=assistant.acceptQuestion({scope:"personal",id:"",prompt:"Original"},{manual:true});
  const [broken,valid]=["A","B"].map(title=>threadRuns.reserve({parent:question.thread,attempt:question.attempt,connection:"test",model,
    recipient:model,request:`launch-${title}`,prompt:"Check",route:{title}}).run!);
  fixture.store.close();
  const db=new Database(join(fixture.root,databaseName));
  db.run("UPDATE thread_runs SET model='{\"provider\":\"p\"}' WHERE id=?",[broken]);
  const extra=JSON.stringify({...model,images:["unexpected"]});
  db.run("UPDATE thread_runs SET model=?,recipient=? WHERE id=?",[extra,extra,valid]);
  db.close();
  const queue=fixture.reopen("test").threadRuns;
  const job=queue.next([],true)!;
  expect(job.id).toBe(valid);
  expect(job.model).toEqual(model);
  expect(job.recipient).toEqual(model);
  expect(queue.next([job.destination],true)).toBeUndefined();
  expect(queue.pending).toBe(true);
  fixture.store.close();
  const check=new Database(join(fixture.root,databaseName));
  expect(check.query("SELECT status,delivery,finished IS NOT NULL done FROM thread_runs WHERE id=?").get(broken))
    .toEqual({status:"failed",delivery:"none",done:1});
  check.close();
  fixture.reopen("test");
});
