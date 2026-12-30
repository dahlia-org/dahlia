import { expect, setSystemTime, test } from "bun:test";
import { Automation } from "../src/main/automation";
import type { AssistantProvider } from "../src/contract/provider";
import { emptyMemory } from "../src/contract/assistant";
import { reviseMemory } from "../src/main/memory";
import { templates, skills } from "../src/contract/agents";
import { LibraryFixture } from "./fixtures/library";
import { assistantRequests, assistantService, automaticModel } from "./fixtures/assistant";

test("learning proposes a skill without granting tools or saving until confirmed",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const proposal={name:"agenda",description:"議題",instructions:"決定事項を先に書く",revision:99};
  const calls:Parameters<AssistantProvider["complete"]>[0][]=[];
  const api=assistantRequests(store, async request=>{calls.push(request);return calls.length===2 ? JSON.stringify(proposal) : "回答";});
  const personal={id:"",scope:"personal",operation:"chat",prompt:"質問"} as const;
  const thread=await api.generate(personal);
  const draft=await api.learn({...personal,thread,prompt:"/learn 手順\n保持"});
  expect(draft).toEqual({...proposal,revision:0});
  expect(JSON.parse(calls[1]!.prompt).request).toBe("手順\n保持");
  expect(calls[1]!.prompt).toContain("回答");
  expect(calls[1]!.tools).toBeUndefined();
  expect(await api.mySkills({})).toEqual([]);
  expect(()=>api.saveSkill({...draft,name:"meeting-search"})).toThrow();
  expect(()=>api.saveSkill({...draft,instructions:"手\u200b順"})).toThrow();
  await api.saveSkill(draft);
  const policy={name:draft.name,revision:1,pinned:true,locked:false};
  await api.setSkillPolicy(policy);
  expect(()=>api.saveSkill({...draft,revision:1,archived:true})).toThrow("固定");
  await api.setSkillPolicy({...policy,pinned:false,locked:true});
  expect(()=>api.saveSkill({...draft,revision:1})).toThrow("ロック");
  await api.setSkillPolicy({...policy,pinned:false});
  expect(()=>api.saveSkill(draft)).toThrow();
  const invoke={...personal,prompt:"/skill:agenda 質問"};
  await api.generate(invoke);
  expect(calls[2]!.system).toContain(proposal.instructions);
  expect(calls[2]!.tools).toBeUndefined();
  await api.generate(personal);
  expect(calls[3]!.system).not.toContain(proposal.instructions);
  expect((await api.mySkills({}))[0]!.uses).toBe(1);
  await api.saveSkill({...draft,revision:1,archived:true});
  await expect(api.generate(invoke)).rejects.toThrow();
  const original=await api.skillVersion({name:draft.name,revision:1});
  await api.saveSkill({...original,revision:2});
  await api.saveAgent({id:"",...templates[0],soul:templates[0].instructions,skills:["user:agenda"],memory:emptyMemory,dreaming:false,paused:true,revision:0});
  expect(()=>api.saveSkill({...draft,revision:3,archived:true})).toThrow("Bot");
  expect((await api.mySkills({}))[0]!.revision).toBe(3);
});

test("only the selected Agent chat receives its latest memory and skills", async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const contexts:string[] = [];
  const api = assistantRequests(store, async input=>{contexts.push(input.system+input.prompt); return "回答";});
  const draft = {id:"",...templates[0],soul:templates[0].instructions,memory:emptyMemory+"特記事項",dreaming:false,paused:true,revision:0};
  expect(()=>api.saveAgent({...draft,skills:["constructor" as never]})).toThrow();
  const agentId = await api.saveAgent({...draft,...automaticModel});
  const request = {id:agentId,scope:"agent",operation:"chat",prompt:"質問"} as const;
  const personal = {...request,id:"",scope:"personal"} as const;
  const thread = await api.generate(request);
  await api.generate(personal);
  await expect(api.generate({...personal,thread})).rejects.toThrow();
  expect(contexts[0]).toContain(draft.soul);
  expect(contexts[0]).toContain(skills["meeting-search"].instructions);
  expect(contexts[1]).not.toContain(skills["meeting-search"].instructions);
  expect(contexts[1]).not.toContain(draft.soul);
  expect(contexts[0]).toContain("特記事項");
  expect(contexts[1]).not.toContain("特記事項");
  const [agent] = await api.agents({});
  await api.saveAgent({...agent!,memory:emptyMemory+"更新済み"});
  expect(()=>api.saveAgent(agent!)).toThrow();
  await api.generate({...request,thread});
  expect(contexts[2]).toContain("更新済み");
  expect(contexts[2]).not.toContain("特記事項");
  expect(contexts.join("")).not.toContain("予算");
  expect(()=>store.assistant.append({id:crypto.randomUUID()},undefined,"user","質問")).toThrow();
});

test("memory changes target exact bullets and fail together on ambiguous references",()=>{
  const memory=emptyMemory+"- first\n- repeat\n- repeat\nother";
  const change={section:"Commitments",before:"first",after:"next"};
  expect(reviseMemory(memory,JSON.stringify([change]))).toBe(memory.replace("first","next"));
  expect(reviseMemory(memory,JSON.stringify([{...change,after:""}]))).toBe(memory.replace("- first\n",""));
  for (const before of ["repeat","first","other"]) expect(()=>reviseMemory(memory,JSON.stringify([change,{...change,before}]))).toThrow();
  expect(()=>reviseMemory(memory,JSON.stringify([{...change,after:"hello\n## Facts"}]))).toThrow();
});

function memoryChat(store:LibraryFixture["store"],complete:AssistantProvider["complete"]) {
  const {service,provider}=assistantService(store,complete);
  provider.models=async()=>["memory-model","memory","early","late"].map(model=>({provider:"provider",model,levels:["low","medium"]}));
  return service.requests(()=>{});
}

test("Dreaming uses only completed private turns before 04:00 and protects later edits",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const cutoff=new Date(2026,11,20,4).getTime();
  const tomorrow=new Date(2026,11,21,4).getTime();
  const api=memoryChat(store, async input=>{
    if (input.prompt.includes("boundary")) setSystemTime(cutoff+1);
    return "answer";
  });
  const {assistant:chat}=store;
  store.preferences.save({...store.preferences.read(),profile:"sensitive"});
  const agent=chat.saveAgent({id:"",name:"係",soul:"private",skills:[],memory:emptyMemory,dreaming:true,paused:false,revision:0,
    unattended:{expected:null,choice:{provider:"provider",model:"memory-model",thinking:"medium"}}});
  const request={id:agent,scope:"agent",operation:"chat",prompt:"initial"} as const;
  let busy=true;
  const reviews:string[]=[];
  const runner=new Automation(store,{complete:async input=>{
    expect(input.background).toBe(true);
    input.beforeSend?.();
    expect(input.tools).toBeUndefined();
    expect(input.model).toBe("memory-model");
    expect(input.thinking).toBe("medium");
    expect(Buffer.byteLength(JSON.parse(input.prompt).dialogue.map((message:{text:string})=>message.text).join(""))).toBeLessThanOrEqual(32000);
    reviews.push(input.prompt+input.system);
    if (reviews.length===2) chat.saveAgent({...chat.agent(agent),memory:emptyMemory+"手動編集"});
    return JSON.stringify([{section:"Commitments",before:"",after:"整理済み"}]);
  }},()=>busy ? "busy" : "idle",()=>{},()=>{});
  try {
    setSystemTime(cutoff-100);
    const thread=await api.generate(request);
    await api.generate({...request,thread,searchMeetings:true,prompt:"shared"});
    await api.generate({...request,thread,prompt:"later"});
    const task=chat.append(request,undefined,"user","task");
    chat.append(request,task,"assistant","result");
    await api.generate({...request,thread:task,prompt:"task followup"});
    await api.generate({...request,prompt:"old thread"});
    setSystemTime(cutoff-86400001);
    const current=await api.generate({...request,prompt:"expired"});
    setSystemTime(cutoff-10);
    await api.generate({...request,thread:current,prompt:"too large"+"い".repeat(9000)});
    await api.generate({...request,thread:current,prompt:"eligible"+"あ".repeat(5000)+"末尾"});
    await api.generate({...request,thread:current,prompt:"boundary"});
    await runner.tick(cutoff);
    busy=false;
    await runner.tick(cutoff-1);
    expect(reviews).toHaveLength(0);
    await runner.tick(cutoff+10);
    expect(reviews[0]).toContain("eligible");
    expect(reviews[0]).toContain("末尾");
    expect(reviews[0]).not.toMatch(/initial|shared|later|task|boundary|sensitive|private|expired|old thread|too large/);
    expect(chat.agent(agent).memory).toContain("- 整理済み");
    await runner.tick(cutoff+20);
    expect(reviews).toHaveLength(1);
    await runner.tick(tomorrow);
    expect(reviews[1]).toContain("boundary");
    expect(reviews[1]).not.toContain("eligible");
    expect(chat.agent(agent).memory).toBe(emptyMemory+"手動編集");
    await runner.tick(tomorrow+86400000);
    expect(reviews).toHaveLength(2);
    await api.generate({...request,prompt:"disabled"});
    chat.saveAgent({...chat.agent(agent),dreaming:false});
    chat.saveAgent({...chat.agent(agent),dreaming:true});
    await runner.tick(tomorrow+2*86400000);
    expect(reviews).toHaveLength(2);
  } finally { setSystemTime(); }
});

test("each Agent runs at its own local minute, at most once a day, with its automation model",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const api=memoryChat(store,async()=>"reply");
  const create=(name:string,dreamTime:string)=>store.assistant.saveAgent({
    id:"",name,dreamTime,soul:"",skills:[],memory:emptyMemory,dreaming:true,paused:false,revision:0,
    unattended:{expected:null,choice:{provider:"provider",model:name,thinking:"low"}},
  });
  const late=create("late","19:15"),early=create("early","07:42");
  const time=(hour:number,minute:number)=>new Date(2026,11,20,hour,minute).getTime();
  const sent:string[]=[];
  const runner=new Automation(store,{complete:async input=>{
    input.beforeSend?.();
    expect(input.thinking).toBe("low");
    expect(JSON.parse(input.prompt).dialogue[0].text).toBe(input.model);
    sent.push(input.model);
    return "[]";
  }},()=>"idle",()=>{},()=>{});
  try {
    setSystemTime(time(6,0));
    for (const [id,prompt] of [[late,"late"],[early,"early"]] as const)
      await api.generate({id,scope:"agent",operation:"chat",prompt});
    await runner.tick(time(7,41));
    expect(sent).toEqual([]);
    await runner.tick(time(7,42));
    expect(sent).toEqual(["early"]);
    setSystemTime(time(8,0));
    store.assistant.saveAgent({...store.assistant.agent(early),dreamTime:"09:00"});
    await api.generate({id:early,scope:"agent",operation:"chat",prompt:"early"});
    await runner.tick(time(19,14));
    expect(sent).toEqual(["early"]);
    await runner.tick(time(19,15));
    expect(sent).toEqual(["early","late"]);
    expect(fixture.reopen().assistant.agent(early).dreamTime).toBe("09:00");
  } finally {setSystemTime();}
});

test("moving the first memory review later retains yesterday's pending turns",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const api=memoryChat(store,async()=>"answer");
  const id=store.assistant.saveAgent({id:"",name:"係",soul:"",skills:[],memory:emptyMemory,dreaming:true,dreamTime:"04:00",
    paused:false,revision:0,unattended:{expected:null,choice:{provider:"provider",model:"memory"}}});
  try {
    setSystemTime(new Date(2026,11,19,6));
    await api.generate({id,scope:"agent",operation:"chat",prompt:"yesterday"});
    setSystemTime(new Date(2026,11,20,3));
    store.assistant.saveAgent({...store.assistant.agent(id),dreamTime:"09:00"});
    const sent:string[]=[];
    const runner=new Automation(store,{complete:async input=>{sent.push(input.prompt);return "[]";}},()=>"idle",()=>{},()=>{});
    await runner.tick(new Date(2026,11,20,9).getTime());
    expect(sent[0]).toContain("yesterday");
  } finally {setSystemTime();}
});

test("Dreaming waits for the Agent automation model instead of using the chat default",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const cutoff=new Date(2026,11,20,4).getTime();
  const api=assistantRequests(store, async()=>"answer");
  const agent=store.assistant.saveAgent({...automaticModel,id:"",name:"係",soul:"",skills:[],memory:emptyMemory,dreaming:true,paused:false,revision:0});
  const sent:Parameters<AssistantProvider["complete"]>[0][]=[];
  const runner=new Automation(store,{complete:async input=>{sent.push(input);return "[]";}},()=>"idle",()=>{},()=>{});
  try {
    setSystemTime(cutoff-10);
    await api.generate({id:agent,scope:"agent",operation:"chat",prompt:"remember this"});
    store.assistant.saveModels(agent,{unattended:{expected:automaticModel.unattended.choice,choice:null}});
    await runner.tick(cutoff+10);
    expect(store.preferences.read()).toMatchObject({provider:"fixture",model:"mock"});
    expect(sent).toBeEmpty();
    store.assistant.saveModels(agent,{unattended:{expected:null,choice:{provider:"provider",model:"memory-model"}}});
    await runner.tick(cutoff+20);
    expect(sent).toMatchObject([{provider:"provider",model:"memory-model"}]);
    expect(sent[0]!.prompt).toContain("remember this");
  } finally { setSystemTime(); }
});
