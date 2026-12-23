import { expect, test } from "bun:test";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { agentLink, parseAgentLink } from "../src/contract/agent-link";
import { agentLinks } from "../src/main/agent-links";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const id="5132e690-a735-43da-9aba-d31f93233e99";
const root=`dahlia-bun://agents/${id}`;

test("Agent URLs use the prototype scheme and a stable home identifier, never a conversation or name",()=>{
  expect(agentLink({id:id.toUpperCase()})).toBe(`${root}/chat`);
  expect(parseAgentLink(`${root.toUpperCase()}/chat`)).toEqual({id});
  expect(()=>agentLink({id:"記録係"})).toThrow();
  for (const path of ["views/設計 資料/予算100%.md","work/Accounts/dashboard.html","work/a+b.markdown","views/%2F.htm"]) {
    const href=agentLink({id,path});
    expect(href).toBe(`${root}/view/${path.split("/").map(encodeURIComponent).join("/")}`);
    expect(parseAgentLink(href)).toEqual({id,path});
  }
});

test("Only in-app chat may resolve links using the Swift app scheme",()=>{
  const chat=`dahlia://agents/${id}/chat`;
  expect(parseAgentLink(chat)).toBeUndefined();
  expect(parseAgentLink(chat,"chat")).toEqual({id});
  expect(parseAgentLink(`dahlia://agents/${id}/view/views/a.md`,"chat")).toEqual({id,path:"views/a.md"});
});

test("Only exact Agent chat and static document destinations are recognized",()=>{
  for (const href of ["",`https://agents/${id}/chat`,`dahlia-bun://name@agents/${id}/chat`,
    `dahlia-bun://agents:1/${id}/chat`,`dahlia-bun://agents/記録係/chat`,`${root}/chat/`,`${root}/chat/extra`,
    `${root}/chat?`,`${root}/chat#thread`,`${root}/view`,`${root}/view/work//a.md`,`${root}/view/work/../views/a.html`,
    `${root}/view/work/%2E%2E/notes.md`,`${root}/view/work/%ZZ.md`,`${root}/view/views/%FF.md`,
    `${root}/view/views/%5Cnotes.md`,`${root}/view/views/a%2Fb.md`,`${root}/view/work/%00.md`,
    `${root}/view/views/a.md?command=open`,`${root}/view/work/a.md#here`,`${root}/view/work/a.md\n`,
    `${root}/view/views/app`,`${root}/view/views/run.js`,`${root}/view/SOUL.md`,`${root}/view/work/${"a".repeat(1024)}.md`]) {
    expect(parseAgentLink(href,"chat")).toBeUndefined();
  }
  expect(()=>agentLink({id,path:"views/app"})).toThrow();
});

test("A cold start retains the last valid chat and notifies only after the main view is listening",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const first=assistant.saveAgent(initial);
  const second=assistant.saveAgent({...initial,name:"記録係"});
  let notifications=0;
  const links=agentLinks({requireAgent:agent=>assistant.agent(agent),notify:()=>notifications++,showFile:()=>{throw new Error("Unexpected document");}});
  links.open({id:first});
  links.openAgentLink({href:agentLink({id:second})});
  expect(()=>links.openAgentLink({href:`${root}/chat`})).toThrow();
  expect(notifications).toBe(0);
  expect(links.takeAgentChat()).toBe(second);
  expect(links.takeAgentChat()).toBeNull();
  links.openAgentLink({href:`dahlia://agents/${first}/chat`});
  expect(notifications).toBe(1);
  expect(links.takeAgentChat()).toBe(first);
});

test("A document link still opens after a rename and a broken view registration, without changing the pending chat",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const agent=assistant.saveAgent(initial);
  const path="work/report.md";
  const href=agentLink({id:agent,path});
  assistant.saveAgent({...assistant.agent(agent),name:"New name"});
  const home=assistant.home(agent);
  writeFileSync(join(home.path,"agent.json"),"not JSON");
  writeFileSync(join(home.path,path),"# Report");
  const opened:string[]=[];
  const links=agentLinks({requireAgent:target=>assistant.agent(target),notify:()=>{throw new Error("Unexpected navigation");},
    showFile:target=>{opened.push(assistant.viewReader(target.id).file(target.path)!.body);}});
  links.open({id:agent});
  links.openAgentLink({href});
  expect(()=>links.openAgentLink({href:`${root}/view/views/app`})).toThrow();
  expect(opened).toEqual(["# Report"]);
  expect(links.takeAgentChat()).toBe(agent);
});
