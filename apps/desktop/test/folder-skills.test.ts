import { expect, test } from "bun:test";
import { linkSync, mkdirSync, symlinkSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { initial } from "./fixtures/agent-conversation";
import { assistantRequests, automaticModel } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const skill=(name:string,body:string)=>`---\nname: ${name}\ndescription: "週次の確認"\n---\n${body}`;

test("folder skills use the original Agent folder, refresh per turn and only expose metadata to the panel",async()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const id=assistant.saveAgent({...initial,...automaticModel,name:"会議 Prep",skills:["meeting-search"]});
  const other=assistant.saveAgent({...initial,...automaticModel});
  expect(assistant.agentSkills(id).items).toEqual([]);
  const path=assistant.skillFolder(id);
  expect(path).toBe(join(fixture.root,"Dahlia","agents","会議 Prep","skills"));
  mkdirSync(join(path,"weekly"));
  const file=join(path,"weekly","SKILL.md");
  writeFileSync(file,skill("weekly","First local instruction"));
  expect(assistant.agentSkills(id)).toMatchObject({items:[{name:"weekly",description:"週次の確認"}],skipped:[]});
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
  expect(assistant.agentSkills(id)).toMatchObject({items:[],skipped:["alias","hidden","invalid","linked"]});
  expect(assistant.skillInstructions(assistant.agent(id))).toBe("");
  const unsafe=assistant.saveAgent({...initial,name:"../other"});
  const safe=assistant.skillFolder(unsafe);
  expect(safe).toBe(join(fixture.root,"Dahlia","agents","agent-"+unsafe,"skills"));
  assistant.saveAgent({...assistant.agent(unsafe),name:"Corrected"});
  expect(assistant.skillFolder(unsafe)).toBe(safe);
});

test("filesystem aliases cannot share skills between agents",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const first=assistant.saveAgent({...initial,name:"Café"});
  const path=assistant.skillFolder(first);
  mkdirSync(join(path,"local"));
  writeFileSync(join(path,"local","SKILL.md"),skill("local","Private instruction"));
  const alias=assistant.saveAgent({...initial,name:"Cafe\u0301"});
  expect(assistant.skillFolder(alias)).not.toBe(path);
  expect(assistant.skillInstructions(assistant.agent(first))).toContain("Private instruction");
  expect(assistant.skillInstructions(assistant.agent(alias))).not.toContain("Private instruction");
});

test("both rename paths preserve folder skills across restart and old-name reuse",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const id=assistant.saveAgent({...initial,name:"Original"});
  const path=assistant.skillFolder(id);
  mkdirSync(join(path,"local"));
  writeFileSync(join(path,"local","SKILL.md"),skill("local","Original only"));
  assistant.saveIdentity({id,revision:1,name:"Middle",avatar:"mascot:K2",color:"#c9b8e8"});
  expect(assistant.skillFolder(id)).toBe(path);
  assistant.saveAgent({...assistant.agent(id),name:"Final"});
  const reopened=fixture.reopen().assistant;
  const other=reopened.saveAgent({...initial,name:"Original"});
  expect(reopened.skillFolder(id)).toBe(path);
  expect(reopened.agentSkills(id).folder).toBe("Original");
  expect(reopened.skillInstructions(reopened.agent(id))).toContain("Original only");
  expect(reopened.skillFolder(other)).not.toBe(path);
  expect(reopened.skillInstructions(reopened.agent(other))).not.toContain("Original only");
});
