import { expect, test } from "bun:test";
import { join } from "node:path";
import { initialRule } from "../src/contract/intake";
import type { Completion } from "../src/contract/provider";
import { Automation } from "../src/main/automation";
import { Assistant } from "../src/main/assistant";
import { connections } from "../src/main/connections";
import { MeetingErrors } from "../src/main/meeting-errors";
import { Databricks } from "../src/platform/databricks";
import { withTokenLock } from "../src/storage/connections";
import type { Store } from "../src/storage/store";
import { initial } from "./fixtures/agent-conversation";
import { configureModel } from "./fixtures/assistant";
import { choice } from "./fixtures/agent-turns";
import { LibraryFixture } from "./fixtures/library";

const script=`const drive=process.argv[1]==="drive";
for await (const line of console) {
  const {id,method,params}=JSON.parse(line);
  if (id==null) continue;
  const result=method==="initialize" ? {protocolVersion:params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:drive ? "drive" : "mail",version:"1"}} :
    method==="tools/list" ? {tools:drive ? [{name:"search_files",annotations:{readOnlyHint:true},inputSchema:{type:"object"}}] :
      [{name:"get_message",annotations:{readOnlyHint:true},inputSchema:{type:"object"}},
      {name:"search_messages",annotations:{readOnlyHint:true},inputSchema:{type:"object"}},
      {name:"list_messages",annotations:{readOnlyHint:true},inputSchema:{type:"object"}},
      {name:"send_message",inputSchema:{type:"object"}}]} : {content:[{type:"text",text:(drive ? "File for " : "Message body for ")+params.arguments.key}]};
  console.log(JSON.stringify({jsonrpc:"2.0",id,result}));
}`;

async function setup(fixture:LibraryFixture) {
  const {store,root}=fixture;
  configureModel(store);
  const vault=()=>{ const data=new Map<string,string>(); return {get:async(key:string)=>data.get(key) ?? null,set:async(key:string,value:string)=>{data.set(key,value);},remove:async(key:string)=>data.delete(key)}; };
  const registry=connections(root,"",()=>false,root,new Databricks(root,withTokenLock,vault()),vault());
  await Bun.write(join(root,".claude.json"),JSON.stringify({mcpServers:{
    mail:{command:process.execPath,args:["-e",script]},drive:{command:process.execPath,args:["-e",script,"drive"]}
  }}));
  for (const candidate of await registry.handlers.importCandidates({source:"Claude"})) {
    const {servers}=await registry.handlers.connections({action:"import",source:"Claude",digest:candidate.digest});
    const server=servers.find(item=>item.name===candidate.name)!;
    await registry.handlers.connections({action:"enable",id:server.id,harness:"Pi",enabled:true});
  }
  const agent=store.assistant.saveAgent({...initial,paused:false,unattended:{expected:null,choice}});
  const requests:Completion[]=[];
  const reply=Promise.withResolvers<string>();
  const sent=Promise.withResolvers<void>();
  const connectors={...registry,environment:async()=>({})};
  const service=new Assistant(store,{accountRevision:1,models:async()=>[choice],complete:async request=>{
    request.beforeSend?.();
    requests.push(request);
    sent.resolve();
    return reply.promise;
  }},()=>{},{errors:new MeetingErrors(()=>{}),media:{preview:async()=>""},connections:connectors});
  return {agent,service,connectors,api:service.requests(()=>{}),requests,reply,sent:sent.promise};
}

function receive(store:Store,agent:string,now:number) {
  const connection={host:"fixture.cloud.databricks.com",service:"system.ai.gmail",registration:"first"};
  store.preferences.save({...store.preferences.read(),intakeProvider:"fixture",intakeModel:"model"});
  const rule={...initialRule(connection.service),action:"Draft a reply"};
  store.tasks.intake.save({agent,connection,enabled:true,rule},now);
  const attempt=store.tasks.intake.begin(now)!;
  expect(attempt.prompt).not.toContain("Draft a reply");
  store.tasks.intake.finish(attempt,{status:"success",observed:1,items:[{key:"m-1",note:"Reply about the trip",topic:"Trip",occurred:now-10}],response:"Private raw"},now);
}

test("an incoming notice can look up related email and files across enabled MCPs after an approved inbox read",async()=>{
  using fixture=new LibraryFixture();
  const {agent,service,api,requests,reply,sent}=await setup(fixture);
  const now=Date.now();
  receive(fixture.store,agent,now);
  const {intake}=fixture.store.tasks;
  const source=intake.list(agent)[0]!;
  intake.save({...source,previous:source,enabled:false,rule:{...source.rule,instructions:"Only travel requests"}},now);
  const running=service.agentTurns.tick(now);
  await sent;
  const tools=requests[0]!.tools!;
  const names=tools.definitions.map(tool=>tool.name);
  const detail=names.find(name=>name.endsWith("_get_message"))!;
  expect(detail).toBeDefined();
  const files=names.find(name=>name.endsWith("_search_files"))!;
  expect(files).toBeDefined();
  expect(names.some(name=>name.endsWith("_search_messages"))).toBe(true);
  expect(names.some(name=>name.includes("_send_") || name.endsWith("_list_messages"))).toBe(false);
  await expect(tools.execute(files,{key:"Trip"})).rejects.toThrow("incoming");
  const thread=fixture.store.assistant.turns.current(agent)!.thread;
  const address={id:agent,scope:"agent",thread} as const;
  await expect(tools.execute(detail,{key:"m-1"})).rejects.toThrow("incoming");
  expect(await api.pendingChatReviews({})).toBeEmpty();
  const approve=async()=>api.reviewTool({...address,review:(await api.conversations(address)).review!.id,allow:true});
  const read=tools.execute("inbox_read",{});
  await approve();
  const [event]=JSON.parse(await read).events;
  expect(event).toMatchObject({kind:"incoming",service:"system.ai.gmail",key:"m-1"});
  expect(event).not.toHaveProperty("automation_instructions");
  expect(event).not.toHaveProperty("instructions");
  expect(requests[0]!.system).not.toContain("automation_instructions");
  const call=tools.execute(detail,{key:"m-1"});
  expect((await api.conversations(address)).review).toMatchObject({kind:"external",name:"get_message"});
  await approve();
  expect(await call).toContain("Message body for m-1");
  const lookup=tools.execute(files,{key:"Trip"});
  expect((await api.conversations(address)).review).toMatchObject({kind:"external",service:"drive",name:"search_files"});
  await approve();
  expect(await lookup).toContain("File for Trip");
  reply.resolve("Handled");
  await running;
});

test("a notice without an incoming event connects no MCP server",async()=>{
  using fixture=new LibraryFixture();
  const {agent,service,requests,reply}=await setup(fixture);
  const {tasks}=fixture.store;
  const {item_id:id}=tasks.items.create(agent,"attempt",{kind:"question",title:"Pick",body:"",options:[],recommended:null},null);
  tasks.items.decide({agent,id,revision:1,action:"answer",answer:"Yes"});
  const running=service.agentTurns.tick();
  expect(requests[0]!.tools!.definitions.map(tool=>tool.name).some(name=>name.startsWith("mcp_"))).toBe(false);
  reply.resolve("Handled");
  await running;
});

test("a personal timer waits for recording and runs once without borrowing connected Bot tools",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {service,requests,connectors,reply}=await setup(fixture);
  let recording=true;
  const runner=new Automation(store,{complete:async()=>{throw new Error("Unexpected Bot run");}},
    ()=>recording ? "recording" : "idle",()=>{},()=>{},undefined,undefined,undefined,
    {approvals:service.approvals,connectors,personal:prompt=>service.runPersonalSchedule(prompt)});
  const api=runner.requests();
  const at=Date.now()+60000;
  await api.savePersonalSchedule({at,trigger:"daily",minutes:0,prompt:"Morning note"});
  await runner.tick(at);
  expect(requests).toBeEmpty();
  recording=false;
  reply.resolve("Good morning");
  await Promise.all([runner.tick(at),runner.tick(at)]);
  expect(requests).toHaveLength(1);
  expect(requests[0]?.tools).toBeUndefined();
  expect(requests[0]?.external).toBeUndefined();
  const [schedule]=await api.personalSchedules({});
  expect(schedule).toMatchObject({status:"done",due:null,thread:store.assistant.threads({id:"",scope:"personal"})[0]!.id});
});
