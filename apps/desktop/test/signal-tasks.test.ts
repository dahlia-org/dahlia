import { expect, test } from "bun:test";
import { initialRule } from "../src/contract/intake";
import { prepareInbox } from "../src/main/agent-actions/inbox";
import type { Store } from "../src/storage/store";
import { conversation, initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const active={...initial,paused:false,dreaming:false};

function channel(store:Store,agent:string,registration:string) {
  const {intake,signals}=store.tasks;
  store.preferences.save({...store.preferences.read(),intakeProvider:"fixture",intakeModel:"model"});
  const connection={host:"fixture.cloud.databricks.com",service:"system.ai.gmail",registration};
  const id=intake.save({agent,connection,enabled:true,
    rule:initialRule(connection.service)},Date.now());
  const source=intake.get(agent,id);
  return (note:string,topic?:string)=>{
    const now=Date.now();
    intake.items.deliver({...source,destination:intake.requireModel()},{key:crypto.randomUUID(),occurred:now,note,topic},now,"ja");
    return signals.list(agent,0,50).find(event=>event.note===note)!.id;
  };
}

test("only an undecided note in the same source and topic suggests the approved task across restarts",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent(active);
  const chat=await conversation(store,agent);
  const deliver=channel(store,agent,"one");
  const first=deliver("Initial note","Budget");
  const missing=deliver("No topic");
  const receipt=await chat.approve("thread_launch",{message:"Review proposal",client_request_id:"budget",event_ids:[first,missing]});
  const run=store.tasks.claim()!;
  store.tasks.finish(run,{body:"Private task response",kind:"question"});
  const second=deliver("Follow-up","Budget");
  deliver("Unrelated","Other");
  deliver("No topic either");
  channel(store,agent,"two")("Different connection","Budget");
  const other=store.assistant.saveAgent({...active,name:"Other"});
  channel(store,other,"one")("Different agent","Budget");
  await chat.finish();
  const {tasks}=fixture.reopen();
  const hints=()=>tasks.inbox().tasks.filter(item=>item.related).map(({id,related})=>({id,related}));
  const target={id:receipt.task_id,thread:tasks.inbox(agent,"all",undefined,receipt.task_id).tasks[0]!.thread!,title:"Review proposal"};
  expect(hints()).toEqual([{id:second,related:[target]}]);
  expect(tasks.inbox(agent,"all",undefined,second).tasks[0]?.related).toEqual([target]);
  const read=(includeTasks=true)=>prepareInbox(tasks,agent,"read",includeTasks,"inbox_read",{});
  expect(read().review).toMatchObject({page:{related:{[second]:[target]}}});
  const result=read().apply() as {events:{event_id:string;related_tasks?:object[]}[]};
  expect(result.events.filter(event=>event.related_tasks).map(event=>[event.event_id,event.related_tasks])).toEqual([
    [second,[{task_id:target.id,thread_id:target.thread}]],
  ]);
  expect(JSON.stringify(result)).not.toContain("Private task response");
  expect(JSON.stringify(read(false).review)).not.toContain(target.thread);
  expect(read(false).apply()).toMatchObject({events:[],tasks:[]});
  const review=read();
  const task=()=>tasks.inbox(agent,"all",undefined,target.id).tasks[0]!;
  tasks.resolveTask({...task(),expected:null,resolution:"done"});
  expect(hints()).toBeEmpty();
  expect(review.apply).toThrow("Inbox changed");
  tasks.resolveTask({...task(),expected:"done",resolution:null});
  expect(hints()).toHaveLength(1);
  tasks.signals.close(agent,tasks.signals.select(agent,[second]));
  expect(hints()).toBeEmpty();
});

test("queued links become hints only on promotion; cancelled and repeated handoffs never add a candidate",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {tasks}=store;
  const agent=store.assistant.saveAgent(active);
  const chat=await conversation(store,agent);
  const deliver=channel(store,agent,"one");
  const {task_id}=await chat.approve("thread_launch",{message:"Plan",client_request_id:"plan"});
  const run=tasks.claim()!;
  const queue=(message:string,event_ids:string[])=>chat.approve("thread_send",{task_id,message,mode:"queue",client_request_id:message,event_ids});
  const stopped=await queue("Cancel",[deliver("First","Cancelled")]);
  await queue("Continue",[deliver("Second","Plan"),deliver("Third","Plan")]);
  deliver("Ignored","Cancelled");
  const next=deliver("Fourth","Plan");
  const related=()=>tasks.signals.related(agent,tasks.signals.list(agent,0,20));
  expect(related()).toBeUndefined();
  tasks.followUps.cancel(agent,task_id,stopped.run_id);
  tasks.finish(run,{body:"Ready"});
  expect(related()).toBeUndefined();
  expect(tasks.dispatch(Date.now())).toBe(1);
  expect(related()).toEqual({[next]:[{id:task_id,thread:expect.any(String),title:"Plan"}]});
  await chat.finish();
});
