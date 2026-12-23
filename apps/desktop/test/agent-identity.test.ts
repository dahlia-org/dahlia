import { expect, test } from "bun:test";
import { initial } from "./fixtures/agent-conversation";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const identity={name:"  Planner  ",avatar:"mascot:K2",color:"#c9b8e8"} as const;

test("a profile edit follows the current automatic title without reordering or rewriting Agent settings",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const api=assistantService(fixture.store,async()=>"unused").service.requests(()=>{});
  const id=assistant.saveAgent({...initial,smartRouting:false});
  const profile=assistant.agent(id);
  const target={scope:"agent",id} as const;
  const previous=assistant.turns.open(id).thread;
  assistant.update({...target,thread:previous,archived:true});
  const current=assistant.turns.open(id).thread;
  const before=assistant.thread(target,current)!;
  const edit={id,revision:profile.revision,...identity,soul:"ignore",memory:"ignore",smartRouting:true};
  await api.saveAgentIdentity(edit);
  expect(assistant.agent(id)).toEqual({...profile,...identity,name:"Planner",revision:profile.revision+1});
  expect(assistant.thread(target,current)).toEqual({...before,title:"Planner"});
  expect(assistant.thread(target,previous)?.title).toBe(initial.name);
  expect(()=>assistant.saveIdentity({...edit,name:"Stale"})).toThrow("開き直して");
  const reopened=fixture.reopen().assistant;
  expect(reopened.thread(target,current)?.title).toBe("Planner");
  reopened.saveAgent({...reopened.agent(id),name:"Next"});
  expect(reopened.thread(target,current)?.title).toBe("Next");
});

test.each(["question","manual","same name"])("renaming leaves a %s title intact",kind=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const id=assistant.saveAgent(initial);
  const target={scope:"agent",id} as const;
  const title=kind==="manual" ? "Roadmap" : initial.name;
  const thread=kind==="question" ? assistant.append(target,undefined,"user",title,1) : assistant.turns.open(id).thread;
  if (kind!=="question") assistant.update({...target,thread,title});
  assistant.saveIdentity({id,revision:1,...identity});
  expect(fixture.reopen().assistant.thread(target,thread)?.title).toBe(title);
});

test("failed saves roll back the name and current dialogue together",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const id=assistant.saveAgent(initial);
  const {thread}=assistant.turns.open(id);
  const profile=assistant.agent(id);
  for (const invalid of [{name:" "},{name:"A".repeat(81)},{color:"invalid"},{revision:2}]) {
    expect(()=>assistant.saveIdentity({id,revision:1,...identity,...invalid})).toThrow();
  }
  assistant.saveAgent({...initial,name:"Taken"});
  expect(()=>assistant.saveIdentity({id,revision:1,...identity,name:"taken"})).toThrow("同じ名前");
  const unattended={expected:{provider:"fixture",model:"stale"},choice:null};
  expect(()=>assistant.saveAgent({...profile,name:"Not saved",unattended})).toThrow("モデルが変更");
  expect(assistant.agent(id)).toEqual(profile);
  expect(assistant.thread({scope:"agent",id},thread)?.title).toBe(initial.name);
});
