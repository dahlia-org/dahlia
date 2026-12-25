import { expect, test } from "bun:test";
import { Automation } from "../src/main/automation";
import type { Store } from "../src/storage/store";
import { initial } from "./fixtures/agent-conversation";
import { automaticModel, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

function createAgent(store:Store,name:string) {
  return store.assistant.saveAgent({...initial,...automaticModel,name,paused:false,dreaming:false});
}

function schedule(store:Store,agent:string,prompt:string) {
  const id=store.tasks.schedule({agent,trigger:"interval",minutes:15,prompt});
  store.tasks.changeSchedule({id,agent,action:"run"});
}

function suspended(store:Store) {
  configureModel(store);
  const calls=new Map<string,{signal:AbortSignal;finish:()=>void}>();
  const runner=new Automation(store,{async complete(input,signal){
    input.beforeSend!();
    const reply=Promise.withResolvers<string>();
    calls.set(JSON.parse(input.prompt).request,{signal,finish:()=>reply.resolve("Report")});
    signal.addEventListener("abort",()=>reply.reject(signal.reason),{once:true});
    return reply.promise;
  }},()=>"idle",()=>{},()=>{});
  return {runner,calls};
}

test("an explicit request skips a busy agent without starting a second job of either mode",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {runner,calls}=suspended(store);
  const first=createAgent(store,"First"), second=createAgent(store,"Second"), third=createAgent(store,"Third");
  schedule(store,first,"Background");
  const background=runner.tick();
  store.tasks.assign({agent:first,prompt:"Same home"});
  const id=store.tasks.assign({agent:second,prompt:"Explicit"});
  store.tasks.assign({agent:third,prompt:"Another"});
  schedule(store,third,"Periodic");
  const manual=runner.tick();
  await runner.tick();
  expect([...calls.keys()]).toEqual(["Background","Explicit"]);
  await runner.requests().changeTask({id,agent:second,action:"cancel"});
  await manual;
  expect(calls.get("Explicit")!.signal.aborted).toBeTrue();
  expect(calls.get("Background")!.signal.aborted).toBeFalse();
  expect(runner.processing).toBeTrue();
  expect(store.tasks.inbox(second).tasks[0]!.status).toBe("cancelled");
  calls.get("Background")!.finish();
  await background;
  expect(runner.processing).toBeFalse();
  const same=runner.tick();
  const parallel=runner.tick();
  expect([...calls.keys()]).toEqual(["Background","Explicit","Same home","Periodic"]);
  runner.shutdown();
  await Promise.all([same,parallel,runner.tick()]);
  expect(runner.processing).toBeFalse();
  expect([...calls.values()].every(call=>call.signal.aborted)).toBeTrue();
  expect(store.tasks.inbox(third).tasks.find(task=>task.prompt==="Another")?.status).toBe("pending");
});

test("manual priority is bounded and FIFO within each mode, without bypassing busy or recording",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  configureModel(store);
  const agent=createAgent(store,"Queue");
  let availability:"idle"|"recording"|"busy"="busy";
  const calls:string[]=[];
  const runner=new Automation(store,{async complete(input){
    calls.push(JSON.parse(input.prompt).request);
    return "OK";
  }},()=>availability,()=>{},()=>{});
  schedule(store,agent,"Auto 1");
  schedule(store,agent,"Auto 2");
  for (let index=1;index<=5;index++) store.tasks.assign({agent,prompt:`Manual ${index}`});
  await runner.tick();
  expect(calls).toBeEmpty();
  availability="idle";
  for (let index=0;index<4;index++) await runner.tick();
  expect(calls).toEqual(["Manual 1","Manual 2","Manual 3","Auto 1"]);
  availability="recording";
  for (let index=0;index<3;index++) await runner.tick();
  expect(calls.slice(4)).toEqual(["Manual 4","Manual 5"]);
  availability="idle";
  await runner.tick();
  expect(calls.at(-1)).toBe("Auto 2");
});
