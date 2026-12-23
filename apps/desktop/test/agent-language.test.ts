import { expect, test } from "bun:test";
import { agentLanguages, automaticLanguage } from "../src/contract/agent-language";
import type { DisplayLanguage } from "../src/contract/appearance";
import { Automation } from "../src/main/automation";
import { generationContext } from "../src/main/generation-context";
import { initial } from "./fixtures/agent-conversation";
import { assistantService, configureModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

test("automatic responses follow display language for the first turn and use conversation history including recaps thereafter",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const id=store.assistant.saveAgent({...initial,language:automaticLanguage});
  const target={id,scope:"agent" as const};
  const systems:string[]=[];
  let display:DisplayLanguage="ja";
  let fail=false;
  const {service}=assistantService(store,async input=>{
    systems.push(input.system);
    if (fail) { fail=false; throw new Error("offline"); }
    return "Done";
  },{language:()=>display,meetingApplications:async()=>[],open:async()=>true,refresh:()=>{}});
  const api=service.requests(()=>{});
  const thread=await api.sendChat({...target,prompt:"Plan the next steps."});
  const selected={...target,thread};
  await Bun.sleep(0);
  expect(systems[0]).toContain("Start this conversation in 日本語");
  display="en";
  await api.sendChat({...selected,prompt:"続き"});
  await Bun.sleep(0);
  expect(systems[1]).toContain("Match the language of the current conversation");
  expect(await api.compactChat({...selected,prompt:"/compact"})).toBe("compacted");
  expect(store.assistant.chatContext(target,thread)).toEqual({history:[],recap:"Done"});
  await api.sendChat({...selected,prompt:"Next"});
  await Bun.sleep(0);
  for (const system of systems.slice(2,4)) expect(system).toContain("Match the language");
  fail=true;
  await api.sendChat({...selected,prompt:"New topic",freshSession:true});
  await Bun.sleep(0);
  const current=await api.conversations(selected);
  await api.retryChat({...selected,...current.failure!.retry!});
  await Bun.sleep(0);
  expect(systems).toHaveLength(6);
  for (const system of systems.slice(4)) expect(system).toContain("Start this conversation in English");
  for (const system of systems) expect(system).not.toMatch(/\bauto\b/);
});

test("fixed and custom language rules override SOUL without changing the personal or meeting language",()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  configureModel(store);
  const settings={...store.preferences.read(),language:"English"};
  const base={operation:"chat" as const,prompt:"Hello"};
  for (const language of [...Object.values(agentLanguages).slice(1),"Italiano"]) {
    const id=store.assistant.saveAgent({...initial,name:`Agent ${language}`,language,soul:"Always answer in Latin"});
    const context=generationContext(store,{...base,id,scope:"agent"},settings,{display:"ja"});
    const {system}=context.completion("");
    expect(system.indexOf(`Write in ${language}.`)).toBeGreaterThan(system.indexOf("Always answer in Latin"));
    expect(system).toContain("Honor an explicit request");
    expect(system).toContain("Do not switch");
  }
  for (const target of [{scope:"personal" as const,id:""},{id:fixture.id}]) {
    const {system}=generationContext(store,{...base,...target},settings,{display:"ja"}).completion("");
    expect(system).toContain("Language: English");
    expect(system).not.toContain("SOUL.md");
  }
});

test("a new task uses display language and accepting the suggestion continues its conversation",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  configureModel(store);
  const agent=store.assistant.saveAgent({...initial,language:automaticLanguage,paused:false,dreaming:false});
  const calls:{system:string;prompt:string}[]=[];
  const automation=new Automation(store,{complete:async input=>{
    calls.push(input);
    return JSON.stringify({kind:"suggestion",body:"続けますか？"});
  }},()=>"idle",()=>{},()=>{},undefined,undefined,()=>"ja");
  const id=store.tasks.assign({agent,prompt:"Check the agenda"});
  await automation.tick();
  expect(calls[0].system).toContain("Start this conversation in 日本語");
  const {revision}=store.tasks.inbox(agent).tasks[0];
  await automation.requests().replyTask({id,agent,revision,action:"accept"});
  await automation.tick();
  expect(calls[1].system).toContain("Match the language");
  expect(JSON.parse(calls[1].prompt).request).toContain("提案を採用");
});
