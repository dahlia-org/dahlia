import { expect, test } from "bun:test";
import { existsSync, linkSync, mkdirSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { initial } from "./fixtures/agent-conversation";
import { assistantRequests } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const skill=(name:string,body:string)=>`---\nname: ${name}\ndescription: "週次の確認"\n---\n${body}`;

test("folder skills use the current Agent name, refresh per turn and only expose metadata to the panel",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const id=assistant.saveAgent({...initial,name:"会議 Prep",skills:["meeting-search"]});
  const other=assistant.saveAgent(initial);
  expect(assistant.agentSkills(id).items).toEqual([]);
  const path=assistant.skillFolder(id);
  expect(path).toBe(join(fixture.root,"Dahlia","agents","会議 Prep","skills"));
  mkdirSync(join(path,"weekly"));
  const file=join(path,"weekly","SKILL.md");
  writeFileSync(file,skill("weekly","First local instruction"));
  expect(assistant.agentSkills(id)).toEqual({items:[{name:"weekly",description:"週次の確認"}],skipped:[]});
  const systems:string[]=[];
  const api=assistantRequests(fixture.store,async input=>{systems.push(input.system);return "OK";});
  const request={id,scope:"agent",operation:"chat",prompt:"test"} as const;
  const thread=await api.generate(request);
  writeFileSync(file,skill("weekly","Second local instruction"));
  await api.generate({...request,thread});
  await api.generate({...request,id:other});
  await api.generate({...request,id:"",scope:"personal"});
  expect(systems[0]).toContain("First local instruction");
  expect(systems[1]).toContain("Second local instruction");
  expect(systems[1]).not.toContain("First local instruction");
  for (const system of systems.slice(2)) expect(system).not.toContain("local instruction");
});

test("unsafe and invalid local skills are excluded from the catalog and the model",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const id=assistant.saveAgent(initial);
  const path=assistant.skillFolder(id);
  const source=join(fixture.root,"outside");
  writeFileSync(source,skill("linked","private"));
  mkdirSync(join(path,"linked"));
  linkSync(source,join(path,"linked","SKILL.md"));
  symlinkSync(fixture.root,join(path,"alias"));
  for (const [name,value] of [["invalid","bad"],["hidden",skill("hidden","a\u200bb")]]) {
    mkdirSync(join(path,name));
    writeFileSync(join(path,name,"SKILL.md"),value);
  }
  expect(assistant.agentSkills(id)).toEqual({items:[],skipped:["alias","hidden","invalid","linked"]});
  expect(assistant.skillInstructions(assistant.agent(id))).toBe("");
  const unsafe=assistant.saveAgent({...initial,name:"../other"});
  expect(()=>assistant.skillFolder(unsafe)).toThrow();
});

test("filesystem aliases cannot share skills between agents",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const first=assistant.saveAgent({...initial,name:"Café"});
  const path=assistant.skillFolder(first);
  mkdirSync(join(path,"local"));
  writeFileSync(join(path,"local","SKILL.md"),skill("local","Private instruction"));
  const alias=assistant.saveAgent({...initial,name:"Cafe\u0301"});
  if (existsSync(join(path,"..","..","Cafe\u0301","skills"))) {
    expect(()=>assistant.skillFolder(alias)).toThrow();
    expect(()=>assistant.agentSkills(first)).toThrow();
  }
  expect(assistant.skillInstructions(assistant.agent(alias))).not.toContain("Private instruction");
});
