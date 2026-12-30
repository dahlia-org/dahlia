import { expect, test } from "bun:test";
import type { ChatTarget } from "../src/contract/assistant";
import { initial } from "./fixtures/agent-conversation";
import { assistantService, automaticModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";
import { AssistantRuns } from "../src/main/assistant-runs";

test("failed setup releases the generation before notifying dependents",async()=>{
  const runs = new AssistantRuns();
  const run = runs.begin({id:"meeting",operation:"summary"});
  const observed:boolean[]=[];
  await expect(runs.execute(run,()=>{ throw new Error("setup"); },()=>{
    observed.push(runs.busy,run.controller.signal.aborted);
  })).rejects.toThrow("setup");
  expect(observed).toEqual([false,true]);
});

function setup({store}:LibraryFixture) {
  const replies:{signal:AbortSignal;finish:(body:string)=>void}[]=[];
  const {service}=assistantService(store,async (_request,signal,delta)=>{
    const {promise,resolve}=Promise.withResolvers<string>();
    replies.push({signal,finish:resolve});
    delta?.(`stream ${replies.length}`);
    return promise;
  });
  return {replies,service,api:service.requests(id=>store.requireMeeting(id))};
}

for (const scope of [undefined,"personal","agent"] as const) {
  test(`sibling ${scope ?? "meeting"} conversations stream, cancel and retry independently`,async()=>{
    using fixture=new LibraryFixture();
    const {replies,api,service}=setup(fixture);
    const id=scope==="agent" ? fixture.store.assistant.saveAgent({...initial,...automaticModel}) : scope==="personal" ? "" : fixture.id;
    const target:ChatTarget={id,scope};
    const first={...target,thread:await api.sendChat({...target,prompt:"first"})};
    const second={...target,thread:await api.sendChat({...target,prompt:"second"})};
    const active=await api.conversations(first);
    const runId=active.runId!;
    expect(active.started).toBeGreaterThan(0);
    expect(active.threads.filter(row=>row.activity==="running")).toHaveLength(2);
    expect((await api.conversations(target)).activeThread).toBe(second.thread);
    expect((await api.conversations({...target,thread:""})).running).toBe(false);
    expect((await api.chatProgress(first))?.text).toBe("stream 1");
    expect((await api.chatProgress(second))?.text).toBe("stream 2");
    expect(service.state(id).generating).toBeUndefined();
    await expect(api.sendChat({...first,prompt:"duplicate"})).rejects.toThrow("進行中");
    expect(()=>api.updateThread({...second,archived:true})).toThrow("進行中");
    expect(await api.placeThreads({...target,threads:active.threads,settled:true})).toEqual([]);
    await api.interrupt({...second,runId});
    await api.interrupt({...first,id:fixture.other,runId});
    expect(replies.map(reply=>reply.signal.aborted)).toEqual([false,false]);
    await api.interrupt({...first,runId});
    expect(replies.map(reply=>reply.signal.aborted)).toEqual([true,false]);
    replies[0].finish("late");
    await Bun.sleep(0);
    const stopped=await api.conversations(first);
    expect(stopped.messages.map(message=>message.body)).toEqual(["first"]);
    expect(stopped.failure?.status).toBe("cancelled");
    await api.retryChat({...first,...stopped.failure!.retry!});
    expect((await api.conversations(first)).runId).not.toBe(runId);
    await api.interrupt({...first,runId});
    expect(replies[2].signal.aborted).toBe(false);
    replies[2].finish("retry");
    replies[1].finish("original");
    await Bun.sleep(0);
    expect((await api.conversations(first)).messages.map(message=>message.body)).toEqual(["first","retry"]);
    expect((await api.conversations(second)).messages.map(message=>message.body)).toEqual(["second","original"]);
    expect(service.busy).toBe(false);
  });
}

test("capacity rejects before persistence and never blocks another meeting or its summary",async()=>{
  using fixture=new LibraryFixture();
  const {replies,api,service}=setup(fixture);
  const {id,other}=fixture;
  const threads=await Promise.all(["one","two","three"].map(prompt=>api.sendChat({id,prompt})));
  const draft={id,thread:""};
  expect((await api.conversations(draft)).atCapacity).toBe(true);
  expect(service.canvasBusy(id,threads[0])).toBe(true);
  expect(service.canvasBusy(id,"separate")).toBe(false);
  await expect(api.sendChat({...draft,prompt:"four"})).rejects.toThrow("ほかの会話");
  expect((await api.conversations(draft)).threads).toHaveLength(3);
  await api.sendChat({id:other,prompt:"other"});
  const summary=api.generate({id,operation:"summary",base:null,prompt:""});
  const runId=service.state(id).generationRunId!;
  expect(runId).toBeTruthy();
  expect(service.canvasBusy(id,"separate")).toBe(true);
  await api.interrupt({id,thread:threads[0],runId});
  await api.interrupt({id,runId});
  expect(replies.slice(0,4).every(reply=>!reply.signal.aborted)).toBe(true);
  for (const reply of replies) reply.finish("done");
  await expect(summary).rejects.toThrow();
  await Bun.sleep(0);
  expect((await api.conversations(draft)).atCapacity).toBe(false);
  expect(service.busy).toBe(false);
});

test("a blank-thread skill proposal is cancellable without stopping a saved conversation",async()=>{
  using fixture=new LibraryFixture();
  const {replies,api}=setup(fixture);
  const target={id:fixture.id};
  await api.sendChat({...target,prompt:"question"});
  const draft={...target,thread:""};
  const learning=api.learn({...draft,prompt:"/learn make a checklist"});
  const state=await api.conversations(draft);
  expect(state.running).toBe(true);
  await api.interrupt({...draft,runId:state.runId!});
  expect(replies.map(reply=>reply.signal.aborted)).toEqual([false,true]);
  for (const reply of replies) reply.finish("done");
  await expect(learning).rejects.toThrow();
});
