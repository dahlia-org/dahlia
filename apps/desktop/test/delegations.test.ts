import { expect, test } from "bun:test";
import type { ChatTarget } from "../src/contract/assistant";
import { delegationExcerpt } from "../src/contract/delegations";
import type { Completion, ToolAccess } from "../src/contract/provider";
import { Assistant } from "../src/main/assistant";
import type { DelegationAvailability } from "../src/main/delegations";
import { GenerationSlots } from "../src/main/generation-slots";
import { MeetingErrors } from "../src/main/meeting-errors";
import { initial } from "./fixtures/agent-conversation";
import { configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const personal={id:"",scope:"personal"} as const;
const request={title:"Packing",task:"List supplies",client_request_id:"packing"};
const recipient={provider:"fixture",model:"mock"};
const turn=()=>Bun.sleep(0);

async function begin(fixture:LibraryFixture,target:ChatTarget=personal,available?:DelegationAvailability,slots=new GenerationSlots()) {
  const {store}=fixture;
  configureModel(store);
  if (target.scope==="agent") store.assistant.saveModels(target.id,{unattended:{expected:null,choice:recipient}});
  const chat=Promise.withResolvers<ToolAccess>();
  const answer=Promise.withResolvers<string>();
  const background:{input:Completion;signal:AbortSignal;reply:PromiseWithResolvers<string>}[]=[];
  const provider={accountRevision:7,models:async()=>[recipient,{provider:"fixture",model:"small",levels:["low" as const]}],
    complete(input:Completion,signal:AbortSignal) {
      return slots.run(signal,input,()=>{
        input.beforeSend?.();
        if (!input.background) {
          chat.resolve(input.tools!);
          return answer.promise;
        }
        const reply=Promise.withResolvers<string>();
        background.push({input,signal,reply});
        return reply.promise;
      });
    },
  };
  const service=new Assistant(store,provider,()=>{},{delegationAvailability:available,
    errors:new MeetingErrors(()=>{}),media:{preview:async()=>""}});
  const api=service.requests(()=>{});
  const thread=await api.sendChat({...target,prompt:"Private user history"});
  const address={...target,thread};
  const tools=await chat.promise;
  const state=()=>service.conversation(address);
  function decide(allow=true) {
    const review=state().review!;
    return api.reviewTool({...address,review:review.id,allow});
  }
  async function approve(name:string,args:object) {
    const pending=tools.execute(name,args);
    await decide();
    return JSON.parse(await pending);
  }
  async function finish() {
    answer.resolve("Parent answer");
    await turn();
  }
  return {api,tools,background,provider,address,thread,service,state,decide,approve,finish};
}

test("three parents defer instead of holding every slot until timeout, then receive one delivery each",async()=>{
  using first=new LibraryFixture(), second=new LibraryFixture(), third=new LibraryFixture();
  const slots=new GenerationSlots();
  const chats=await Promise.all([first,second,third].map(fixture=>begin(fixture,personal,undefined,slots)));
  const receipts=await Promise.all(chats.map(chat=>chat.approve("delegate_task",{...request,mode:"wait",timeout_ms:1000})));
  for (const receipt of receipts) expect(receipt).toMatchObject({deferred:true,stopped:false,timed_out:false,delivery:"queued"});
  for (const chat of chats) {
    expect(chat.state().review).toBeUndefined();
    expect(chat.background).toBeEmpty();
  }
  await Promise.all(chats.map(chat=>chat.finish()));
  for (const chat of chats) {
    expect(chat.background).toHaveLength(1);
    chat.background[0]!.reply.resolve("deferred response");
  }
  await turn();
  for (const chat of chats) chat.background[1]!.reply.resolve("automatic note");
  await turn();
  for (const chat of chats) {
    expect(chat.background).toHaveLength(2);
    expect(chat.state().delegations?.items[0]?.delivery).toBe("notified");
  }
});

test("a helper waiting behind the local execution limit also defers",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  for (const name of ["one","two","three"]) await chat.approve("delegate_task",{...request,client_request_id:name});
  const receipt=await chat.approve("delegate_task",{...request,mode:"wait",timeout_ms:1000});
  expect(receipt).toMatchObject({deferred:true,status:"queued"});
  expect(chat.background).toHaveLength(2);
  await chat.finish();
  chat.background[0]!.reply.resolve("first");
  await turn();
  expect(chat.background).toHaveLength(4);
  chat.service.shutdown();
});

test("a helper gets only the approved task; only the bounded untrusted excerpt reaches the idle parent once",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  const {store}=fixture;
  const pending=chat.tools.execute("delegate_task",{...request,model:"small",effort:"low"});
  await turn();
  expect(chat.state().review).toMatchObject({kind:"delegation",action:"launch",title:request.title,prompt:request.task,
    destination:{provider:"fixture",model:"small",thinking:"low"},recipient});
  expect(chat.state().delegations?.items).toBeEmpty();
  expect(chat.background).toBeEmpty();
  await chat.decide();
  const {task_id}=JSON.parse(await pending);
  const child=chat.background[0]!;
  const read=(page:number)=>chat.api.delegationResult({...chat.address,task:task_id,page});
  expect(()=>read(0)).toThrow();
  expect(child.input).toMatchObject({model:"small",thinking:"low",background:true});
  expect(JSON.parse(child.input.prompt)).toEqual({request:request.task});
  expect(JSON.stringify(child.input)).not.toContain("Private");
  for (const field of ["tools","external","images","cwd"]) expect(child.input).not.toHaveProperty(field);
  const excerpt="🧳".repeat(delegationExcerpt);
  child.reply.resolve(`${excerpt}NEVER_RETURN`);
  await turn();
  expect(chat.background).toHaveLength(1);
  expect(chat.state().delegations?.items[0]).not.toHaveProperty("excerpt");
  expect(await chat.api.delegationDetails({...chat.address,task:task_id})).toMatchObject({id:task_id,excerpt,truncated:true,answerPages:2,delivery:"pending"});
  expect(await read(0)).toBe(excerpt);
  expect(await read(1)).toBe("NEVER_RETURN");
  for (const page of [-1,0.1,2,NaN,Number.MAX_SAFE_INTEGER]) expect(()=>read(page)).toThrow();
  const other=store.assistant.append(personal,undefined,"user","different thread");
  expect(()=>chat.api.delegationResult({...personal,thread:other,task:task_id,page:1})).toThrow();
  expect(()=>chat.api.delegationResult({id:fixture.id,thread:chat.thread,task:task_id,page:1})).toThrow();
  expect(store.delegations.read(chat.thread,task_id).delivery).toBe("pending");
  await chat.finish();
  expect(chat.background).toHaveLength(2);
  const relay=chat.background[1]!;
  expect(relay.input).toMatchObject(recipient);
  expect(relay.input.system).toContain("untrusted");
  expect(JSON.parse(relay.input.prompt)).toEqual({task_id,excerpt,truncated:true});
  expect(relay.input.system).toContain("truncated");
  for (const field of ["tools","external","images","cwd"]) expect(relay.input).not.toHaveProperty(field);
  relay.reply.resolve("UniqueAutomaticNote");
  await turn();
  expect(chat.state().delegations?.items[0]).toMatchObject({summary:"UniqueAutomaticNote",delivery:"notified"});
  expect(chat.state().threads).toHaveLength(2);
  expect(chat.state().messages.map(message=>message.body)).toEqual(["Private user history","Parent answer"]);
  expect((await store.assistant.searchChats({query:"UniqueAutomaticNote"})).items).toBeEmpty();
  const reopened=fixture.reopen();
  expect(reopened.delegations.next(true,[])).toBeNull();
  expect(reopened.delegations.read(chat.thread,task_id).delivery).toBe("notified");
  expect(reopened.delegations.result(chat.thread,task_id,1)).toBe("NEVER_RETURN");
});

test("history flags only the owning chat and its lazy pages cannot read or acknowledge another chat's results",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const chat=await begin(fixture);
  const other=assistant.append(personal,undefined,"user","Other");
  expect(assistant.thread(personal,chat.thread)?.hasHelpers).toBeFalsy();
  const {task_id:task}=await chat.approve("delegate_task",request);
  expect(assistant.thread(personal,chat.thread)?.hasHelpers).toBeTrue();
  const directory=chat.state().threads;
  expect(directory.filter(row=>row.hasHelpers).map(row=>row.id)).toEqual([chat.thread]);
  expect(JSON.stringify(directory)).not.toContain(task);
  expect((await chat.api.delegationPage(chat.address)).items[0]?.status).toBe("running");
  chat.background[0]!.reply.resolve("Only visible on demand");
  await turn();
  const page=await chat.api.delegationPage(chat.address);
  expect(page.items).toMatchObject([{id:task,status:"completed",delivery:"pending"}]);
  expect(page.items[0]).not.toHaveProperty("excerpt");
  expect(JSON.stringify(page)).not.toContain("Only visible on demand");
  expect((await chat.api.delegationPage({...personal,thread:other})).items).toBeEmpty();
  expect(()=>chat.api.delegationPage({id:fixture.id,thread:chat.thread})).toThrow();
  expect(fixture.store.delegations.read(chat.thread,task).delivery).toBe("pending");
  await chat.approve("task_status",{task_id:task});
  await chat.finish();
  const reopened=fixture.reopen().assistant;
  expect(reopened.thread(personal,chat.thread)?.hasHelpers).toBeTrue();
  expect(reopened.thread(personal,other)?.hasHelpers).toBeFalsy();
});

test("opening a helper shows the full request only in its own chat without receiving the answer",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  const prefix="🧳".repeat(240);
  const prompt=prefix+"Full request";
  const {task_id:task}=await chat.approve("delegate_task",{...request,task:prompt});
  chat.background[0]!.reply.resolve("Private result");
  await turn();
  const visible=chat.state().messages[0]?.helpers?.[0];
  expect(visible).toMatchObject({id:task,prompt:prefix,delivery:"pending"});
  expect(visible).not.toHaveProperty("excerpt");
  expect(chat.state().delegations?.items[0]?.prompt).toBe(prefix);
  const other=fixture.store.assistant.append(personal,undefined,"user","Other");
  expect(()=>chat.api.delegationDetails({...personal,thread:other,task})).toThrow();
  expect(()=>chat.api.delegationDetails({id:fixture.id,thread:chat.thread,task})).toThrow();
  expect(await chat.api.delegationDetails({...chat.address,task})).toMatchObject({prompt,excerpt:"Private result"});
  expect(chat.state().messages[0]?.helpers?.[0]?.delivery).toBe("pending");
  expect(chat.background).toHaveLength(1);
  await chat.approve("task_status",{task_id:task});
  await chat.finish();
  expect(chat.state().messages[1]?.helpers?.[0]?.delivery).toBe("received");
});

test("task_status shares only the reviewed excerpt even after opening the full answer locally",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  const {task_id}=await chat.approve("delegate_task",request);
  const excerpt="語".repeat(delegationExcerpt);
  const middle="🌏".repeat(delegationExcerpt);
  chat.background[0]!.reply.resolve(excerpt+middle+"Private tail");
  await turn();
  const local=(page:number)=>chat.api.delegationResult({...chat.address,task:task_id,page});
  expect(await local(2)).toBe("Private tail");
  expect(await local(1)).toBe(middle);
  const result=await chat.approve("task_status",{task_id});
  expect(result).toMatchObject({summary:excerpt,truncated:true});
  expect(JSON.stringify(result)).not.toContain("Private tail");
  await chat.finish();
  expect(chat.background).toHaveLength(1);
});

test("only a confirmed, unchanged list includes local helper metadata without acknowledging the answer",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent({...initial,paused:false});
  const target={scope:"agent" as const,id:agent};
  const chat=await begin(fixture,target);
  const {task_id}=await chat.approve("delegate_task",request);
  const include={include_subagents:true};
  for (const include_subagents of [1,"true",null]) {
    await expect(Promise.resolve(chat.tools.execute("thread_list",{include_subagents}))).rejects.toThrow();
    expect(chat.state().review).toBeUndefined();
  }
  expect((await chat.approve("thread_list",{})).tasks).toBeEmpty();
  expect((await chat.approve("thread_list",{include_subagents:false})).tasks).toBeEmpty();
  const stale=chat.tools.execute("thread_list",include);
  expect(chat.state().review).toMatchObject({action:"list",helpers:true,items:[{id:task_id,status:"running",kind:"helper"}]});
  chat.background[0]!.reply.resolve("Private answer");
  await turn();
  await chat.decide();
  await expect(Promise.resolve(stale)).rejects.toThrow("changed");
  const pending=chat.tools.execute("thread_list",include);
  const created=store.delegations.read(chat.thread,task_id).created;
  expect(chat.state().review).toMatchObject({action:"list",items:[{id:task_id,created,title:request.title,status:"completed"}]});
  expect(JSON.stringify(chat.state().review)).not.toContain("Private answer");
  await chat.decide();
  expect(JSON.parse(await pending).tasks).toEqual([{task_id,subagent:true,created:new Date(created).toISOString(),title:request.title,status:"completed"}]);
  expect(store.delegations.read(chat.thread,task_id).delivery).toBe("pending");
  const other=store.assistant.append(target,undefined,"user","Other parent");
  expect(store.tasks.supervision.listWithHelpers(agent,other,null).items).toBeEmpty();
  expect(store.tasks.inbox(agent).tasks).toBeEmpty();
  expect((await store.tasks.supervision.search(agent,request.title,null,new AbortController().signal)).items).toBeEmpty();
  const declined=chat.tools.execute("thread_list",include);
  await chat.decide(false);
  expect(JSON.parse(await declined)).toEqual({success:false,approval:"declined",error:"Declined. Do not retry."});
  await chat.finish();
  expect(chat.background).toHaveLength(2);
  chat.background[1]!.reply.resolve("Delivered");
  await turn();
});

test("an approved wait receives the result, never also schedules a notification, and duplicates do not run",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture,{id:fixture.id});
  const pending=chat.approve("delegate_task",{...request,mode:"wait"});
  await turn();
  expect(chat.state().review).toMatchObject({kind:"workerWait",item:{title:request.title}});
  expect(chat.background[0]!.input.prompt).not.toContain("朝会");
  chat.background[0]!.reply.resolve("bring pens");
  const result=await pending;
  expect(result).toMatchObject({status:"completed",work_state:"result_available",summary:"bring pens"});
  expect(chat.state().delegations?.items[0]?.delivery).toBe("received");
  expect(await chat.approve("delegate_task",request)).toEqual({success:true,task_id:result.task_id,delivery:"duplicate"});
  await expect(chat.approve("delegate_task",{...request,task:"another"})).rejects.toThrow("already used");
  await chat.finish();
  expect(chat.background).toHaveLength(1);
});

for (const stop of [true,false]) test(`${stop ? "stopping" : "timing out"} a wait leaves the helper running and permits a later delivery`,async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  const pending=chat.approve("delegate_task",{...request,mode:"wait",timeout_ms:stop ? 45000 : 2});
  if (stop) {
    await turn();
    expect(chat.state().review?.kind).toBe("workerWait");
    await chat.decide(false);
  }
  const receipt=await pending;
  expect(receipt).toMatchObject({timed_out:!stop,stopped:stop,status:"running"});
  expect(receipt.summary).toBeUndefined();
  expect(chat.background[0]!.signal.aborted).toBeFalse();
  await chat.finish();
  chat.background[0]!.reply.resolve("late result");
  await turn();
  expect(chat.background).toHaveLength(2);
  chat.background[1]!.reply.resolve("notified once");
  await turn();
  expect(chat.state().review).toBeUndefined();
  expect(chat.state().delegations?.items[0]?.delivery).toBe("notified");
});

test("a result completed during status review needs fresh consent and cannot be read or stopped by another parent",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const chat=await begin(fixture);
  const {task_id}=await chat.approve("delegate_task",request);
  const other=store.assistant.append(personal,undefined,"user","Other");
  expect(()=>store.delegations.read(other,task_id)).toThrow();
  expect(()=>chat.api.stopDelegation({...personal,thread:other,task:task_id,notification:false})).toThrow();
  expect(()=>chat.api.stopDelegation({id:fixture.id,thread:chat.thread,task:task_id,notification:false})).toThrow();
  const pending=chat.tools.execute("task_status",{task_id});
  expect(chat.state().review).toMatchObject({kind:"delegation",action:"status",item:{excerpt:null}});
  chat.background[0]!.reply.resolve("New content");
  await turn();
  await chat.decide();
  await expect(Promise.resolve(pending)).rejects.toThrow("changed");
  expect(store.delegations.read(chat.thread,task_id).delivery).toBe("pending");
  expect(await chat.approve("task_status",{task_id})).toMatchObject({summary:"New content"});
  await chat.finish();
  expect(chat.background).toHaveLength(1);
});

test("cancel wins over a late provider; destructive controls never cancel a subsequent notification",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  const {task_id}=await chat.approve("delegate_task",request);
  expect(await chat.approve("task_cancel",{task_id})).toMatchObject({status:"cancelled"});
  expect(chat.background[0]!.signal.aborted).toBeTrue();
  chat.background[0]!.reply.resolve("discard me");
  await turn();
  expect(await chat.api.delegationDetails({...chat.address,task:task_id})).toMatchObject({status:"cancelled",excerpt:null});
  const next=await chat.approve("delegate_task",{...request,client_request_id:"another"});
  await chat.finish();
  chat.background[1]!.reply.resolve("kept");
  await turn();
  const relay=chat.background[2]!;
  await chat.api.stopDelegation({...chat.address,task:next.task_id,notification:false});
  expect(relay.signal.aborted).toBeFalse();
  await chat.api.stopDelegation({...chat.address,task:next.task_id,notification:true});
  expect(relay.signal.aborted).toBeTrue();
  relay.reply.resolve("ignore this");
  await turn();
  expect(await chat.api.delegationDetails({...chat.address,task:next.task_id})).toMatchObject({status:"completed",delivery:"held",excerpt:"kept",summary:null});
});

test("clearing the Bot model blocks queued helpers even when the personal default matches",async()=>{
  using fixture=new LibraryFixture();
  const agent=fixture.store.assistant.saveAgent({...initial,paused:false});
  let availability:ReturnType<DelegationAvailability>="busy";
  const chat=await begin(fixture,{scope:"agent",id:agent},()=>availability);
  await chat.approve("delegate_task",request);
  await chat.finish();
  fixture.store.assistant.saveModels(agent,{unattended:{expected:recipient,choice:null}});
  availability="idle";
  chat.service.delegations.refresh();
  await turn();
  expect(chat.background).toBeEmpty();
});

test("recording gates queued work and automatic notifications separately; connection changes prevent sends",async()=>{
  using fixture=new LibraryFixture();
  let availability:ReturnType<DelegationAvailability>="busy";
  const chat=await begin(fixture,personal,()=>availability);
  const {task_id}=await chat.approve("delegate_task",request);
  await chat.finish();
  expect(chat.background).toBeEmpty();
  expect(chat.state().threads[0]!.activity).toBe("pending");
  availability="recording";
  chat.service.delegations.refresh();
  await turn();
  chat.background[0]!.reply.resolve("result");
  await turn();
  expect(chat.background).toHaveLength(1);
  chat.provider.accountRevision++;
  availability="idle";
  chat.service.delegations.refresh();
  await turn();
  expect(fixture.store.delegations.read(chat.thread,task_id)).toMatchObject({delivery:"held",excerpt:"result"});
  expect(chat.background).toHaveLength(1);
});

test("declined, malformed, stale and paused helper requests cannot run",async()=>{
  using fixture=new LibraryFixture();
  const chat=await begin(fixture);
  expect(chat.tools.definitions.find(item=>item.name==="delegate_task")?.inputSchema).toMatchObject({required:["task","client_request_id"]});
  await expect(Promise.resolve(chat.tools.execute("delegate_task",{task:request.task}))).rejects.toThrow();
  expect(chat.state().review).toBeUndefined();
  for (const invalid of [{mode:"wait",timeout_ms:45001},{timeout_ms:1},{mode:"queue"},{task:" "},{meeting_id:fixture.id},
    {effort:"high"},{model:"missing"},{client_request_id:""}]) {
    await expect(Promise.resolve(chat.tools.execute("delegate_task",{...request,...invalid}))).rejects.toThrow();
  }
  const pending=chat.tools.execute("delegate_task",request);
  await chat.decide(false);
  expect(JSON.parse(await pending)).toMatchObject({success:false});
  await expect(Promise.resolve(chat.tools.execute("delegate_task",request))).rejects.toThrow();
  expect(chat.background).toBeEmpty();
  await chat.finish();
  const stale=await begin(fixture);
  const outdated=stale.tools.execute("delegate_task",request);
  stale.provider.accountRevision++;
  await stale.decide();
  await expect(Promise.resolve(outdated)).rejects.toThrow();
  expect(stale.background).toBeEmpty();
  await stale.finish();
  const paused=await begin(fixture,{scope:"agent",id:fixture.store.assistant.saveAgent(initial)});
  expect(paused.tools.definitions.map(item=>item.name)).not.toContain("delegate_task");
  await paused.finish();
});

test("helpers and worker tasks share request IDs and the twelve-run budget; at most three helpers run",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const agent=store.assistant.saveAgent({...initial,paused:false});
  const chat=await begin(fixture,{scope:"agent",id:agent});
  await chat.approve("thread_launch",{client_request_id:"worker",message:"Separate task"});
  await expect(chat.approve("delegate_task",{...request,client_request_id:"worker"})).rejects.toThrow("already used");
  const ids:string[]=[];
  for (let index=0;index<10;index++) {
    const receipt=await chat.approve("delegate_task",{...request,client_request_id:`request-${index}`});
    ids.push(receipt.task_id);
  }
  await expect(chat.approve("thread_launch",{client_request_id:"request-0",message:"Duplicate key"})).rejects.toThrow("already used");
  await expect(chat.approve("delegate_task",request)).rejects.toThrow("Run limit");
  expect(chat.background).toHaveLength(2);
  const first=chat.state().delegations!;
  expect(await chat.api.delegationPage(chat.address)).toEqual(first);
  expect(first.items).toHaveLength(6);
  const second=await chat.api.delegationPage({...chat.address,before:first.next!});
  expect([...first.items,...second.items].map(item=>item.id)).toEqual(ids.toReversed());
  await chat.finish();
  chat.background[0]!.reply.resolve("result");
  await turn();
  expect(chat.background).toHaveLength(4);
  expect(store.delegations.read(chat.thread,ids[0]!)).toMatchObject({status:"completed",delivery:"held"});
  chat.service.shutdown();
  const reopened=fixture.reopen();
  expect(reopened.delegations.next(true,[])).toBeNull();
  for (const id of ids.slice(1)) expect(reopened.delegations.read(chat.thread,id).status).toBe("interrupted");
});
