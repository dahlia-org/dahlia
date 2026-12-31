import { expect, test } from "bun:test";
import { mkdtempSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { connections } from "../src/main/connections";
import { Databricks } from "../src/platform/databricks";
import { withTokenLock } from "../src/storage/connections";
import { serviceAliases } from "../src/contract/gateway";
import { allowsIntakeRead } from "../src/contract/agent-tools";
import { initialRule, unavailableSource, type IntakeRule, type IntakeSource } from "../src/contract/intake";
import type { Completion, IntakeProvider } from "../src/contract/provider";
import { IntakeCoordinator } from "../src/main/intake/coordinator";
import { IntakeSelection } from "../src/main/intake/selection";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const mail="system.ai.gmail";
const slack="system.ai.slack";
const connection={service:mail,host:"fixture.cloud.databricks.com",registration:"initial",server:"gmail"};
const destination={provider:"fixture",model:"reader",thinking:"low" as const};
const draft={rule:initialRule(mail),connection,enabled:true};

test("tool namespaces are stable on reorder, unique across registrations and distinct from local tools",()=>{
  const alias="other.ai.Gmail",custom="example.tools.Foo--__bar",local="system.ai.dahlia",web="system.ai.dahlia_web_access";
  const aliases=serviceAliases([mail,alias,custom,local,web]);
  expect(aliases).toEqual({[mail]:"gmail",[alias]:"gmail_2",[custom]:"foo_bar",[local]:"dahlia_2",[web]:"dahlia_web_access_2"});
  expect(serviceAliases([alias,mail],aliases)).toEqual({[mail]:"gmail",[alias]:"gmail_2"});
  expect(serviceAliases([alias],aliases)).toEqual({[alias]:"gmail_2"});
  const other=serviceAliases([mail],{},Object.values(aliases));
  expect(other[mail]).toBe("gmail_3");
  const policy={allowed:["mcp__gmail__*"],denied:[],workers:{denied:[]}};
  expect(allowsIntakeRead(policy,other[mail],"list")).toBe(false);
  for (const invalid of ["dahlia","x__y","a b","x".repeat(41)]) expect(()=>serviceAliases([mail],{[mail]:invalid})).toThrow();
});
const example={key:"abc123",note:"Reply to the date proposal.",sender:"user@example.org"};
const gmail={items:[{id:example.key,threadId:"topic",sender:example.sender}]};
const link="https://mail.google.com/mail/u/0/#all/abc123";
const slackLink="https://team.slack.com/archives/C123/p1700000000123456";
const timestamp="1700000000.123456";

function selection(service=mail) {
  const source:IntakeSource={...draft,id:"source",agent:"agent",revision:1,since:0,due:0,keepToolDetails:false,connection:{...connection,service},
    rule:{...initialRule(service),domains:service===mail ? ["example.org"] : []}};
  return new IntakeSelection(source,key=>key==="existing",()=>{});
}

function observe(target:IntakeSelection,data:object|string,input:object={},name="list_messages") {
  const result=typeof data==="string" ? {content:[{type:"text",text:data}]} : {structuredContent:data};
  target.observe(name,{failed:false,input,result});
}

test("read proof is independent of the assistant answer; all listing roots must reach a matching terminal request",()=>{
  const target=selection();
  expect(target.outcome("Done").status).toBe("failed");
  observe(target,{...gmail,nextCursor:"next"},{limit:5,filter:{from:"a",to:"b"}});
  observe(target,{items:[]},{limit:10,filter:{from:"a",to:"b"}});
  expect(target.outcome("Done").status).toBe("incomplete");
  observe(target,JSON.stringify(gmail),{cursor:"next",filter:{to:"b",from:"a"},limit:5});
  expect(target.outcome("Done")).toMatchObject({status:"success",observed:1});
  target.observe("read",{input:{},failed:true,result:{isError:true}});
  expect(target.outcome("Done").status).toBe("failed");
  const loop=selection();
  observe(loop,{items:[],nextCursor:"page"});
  observe(loop,{items:[],nextCursor:"page"},{cursor:"page"});
  expect(loop.outcome("Done").status).toBe("incomplete");
  for (const changed of [{limit:5},{channel:"different"},{query:"other"}]) {
    const wrong=selection();
    observe(wrong,{items:[],nextCursor:"next"},{limit:1,channel:"same"});
    observe(wrong,{items:[]},{cursor:"next",limit:1,channel:"same",...changed});
    expect(wrong.outcome("Done").status).toBe("incomplete");
  }
});

test("Slack CSV continues history without limit, but a different thread, search size or incomplete cursor never qualifies",()=>{
  const header="MsgID,Text,Permalink,Cursor\r\n";
  const row=`${timestamp},"line, one\n\"\"two\"\"",${slackLink},next`;
  for (const tool of ["conversations_history","conversations_replies","search"]) {
    const target=selection(slack);
    observe(target,header+row,{channel:"C123",thread:"T",limit:10},tool);
    observe(target,header,{channel:"C123",thread:"T",cursor:"next",limit:""},tool);
    target.execute("event_record",{items:[{...example,key:`C123/${timestamp}`}]});
    expect(target.outcome("Done")).toMatchObject({status:tool==="search" ? "incomplete" : "success",observed:1,items:[{url:slackLink}]});
  }
  const changed=selection(slack);
  observe(changed,header+row,{thread:"T",limit:10},"conversations_replies");
  observe(changed,header,{thread:"other",cursor:"next"},"conversations_replies");
  expect(changed.outcome("").status).toBe("incomplete");
  const missing=selection(slack);
  observe(missing,{messages:[],has_more:true});
  expect(missing.outcome("").status).toBe("incomplete");
});

test("only structured metadata for the same item provides a source action",()=>{
  for (const permalink of [slackLink,slackLink+"7",slackLink.replace("team.","name@team."),slackLink.replace("slack.com","invalid.test")]) {
    const target=selection(slack);
    observe(target,{messages:{matches:[{ts:timestamp,permalink,text:slackLink}]}});
    target.execute("event_record",{items:[{...example,key:timestamp}]});
    expect(target.execute("event_record",{items:[{...example,key:`C999/${timestamp}`}]})).toContain("rejected");
    expect(target.outcome("").items.map(item=>item.url)).toEqual([permalink===slackLink ? slackLink : undefined]);
  }
  const target=selection();
  observe(target,{items:[...gmail.items,{id:"other",sender:example.sender}]});
  target.execute("event_record",{items:[{...example,url:"https://other.example"},{...example,key:"other",ref:{url:link}}]});
  expect(target.outcome("").items.map(item=>item.url)).toEqual([undefined,undefined]);
});

test("rejected batches are atomic, filtered senders are not retained, and duplicate IDs do not consume the budget",()=>{
  const target=selection();
  const items=Array.from({length:22},(_,index)=>({...example,key:String(index)}));
  observe(target,{items:[...gmail.items,...[...items,{...example,key:"existing"}].map(({key,sender})=>({id:key,sender}))]});
  for (const bad of [{sender:"invalid"},{sender:undefined},{note:"a".repeat(501)},{occurred_at:"yesterday"}]) {
    expect(target.execute("event_record",{items:[example,{...example,...bad}]})).toContain("rejected");
    expect(target.outcome("").items).toHaveLength(0);
  }
  target.execute("event_record",{items:[example,example,{...example,key:"existing"}]});
  expect(target.outcome("")).toMatchObject({status:"incomplete",items:[{key:example.key,url:link}]});
  expect(JSON.stringify(target.outcome(""))).not.toContain(example.sender);
  expect(JSON.parse(target.execute("event_record",{items}))).toEqual({added:19,limit_reached:true});
});

test("an allowed sender cannot stand in for an unseen ID, another sender or a message with no sender evidence",()=>{
  for (const item of [{id:"another",sender:example.sender},{id:example.key,sender:"a@other.test"},
    {id:example.key,from:"other@example.org"},{id:example.key,text:example.sender}]) {
    const target=selection();
    observe(target,{items:[item,{id:"good",sender:example.sender}]});
    expect(target.execute("event_record",{items:[{...example,key:"good"},example]})).toContain("rejected");
    expect(target.outcome("")).toMatchObject({status:"incomplete",items:[]});
  }
});

test("mail details supplement a listed ID and conflicting evidence withdraws a selection before saving",()=>{
  for (const detail of [{payload:{headers:[{name:"From",value:"Alex <USER@example.org>"}]}},
    {from:{emailAddress:{address:example.sender}}}]) {
    const target=selection();
    const id=example.key;
    observe(target,{id,...detail},{id},"get_message");
    expect(target.outcome("").status).not.toBe("success");
    observe(target,{messages:[{id,threadId:"topic"}]});
    expect(JSON.parse(target.execute("event_record",{items:[example]})).added).toBe(1);
    expect(target.outcome("")).toMatchObject({status:"success",items:[{key:id,url:link}]});
    observe(target,{id,from:"new@example.org"},{id},"get_message");
    expect(target.outcome("")).toMatchObject({status:"incomplete",items:[]});
  }
  const missing=selection();
  observe(missing,{messages:[{id:example.key}]});
  expect(missing.outcome("").status).toBe("incomplete");
  observe(missing,{id:example.key,from:example.sender},{id:"another"},"get_message");
  expect(missing.execute("event_record",{items:[example]})).toContain("rejected");
});

test("Slack identity combines channel and timestamp, with bare timestamps accepted only when unambiguous",()=>{
  const target=selection(slack);
  observe(target,{messages:[{ts:timestamp,permalink:slackLink}]},{channel:"C123"});
  const first={...example,key:`C123/${timestamp}`},second={...example,key:`C234/${timestamp}`};
  expect(JSON.parse(target.execute("event_record",{items:[{...example,key:timestamp},first]})).added).toBe(1);
  observe(target,{messages:[{ts:timestamp,channel:{id:"C234"}}]});
  expect(target.outcome("")).toMatchObject({status:"incomplete",observed:2,items:[]});
  const qualified=selection(slack);
  observe(qualified,{matches:[{ts:timestamp,permalink:slackLink},{ts:timestamp,channel:"C234"}]});
  expect(JSON.parse(qualified.execute("event_record",{items:[first,second]})).added).toBe(2);
  expect(qualified.outcome("").items.map(item=>item.url)).toEqual([slackLink,undefined]);
  expect(qualified.execute("event_record",{items:[{...example,key:timestamp}]})).toContain("rejected");
  const contradictory=selection(slack);
  observe(contradictory,{messages:[{ts:timestamp,permalink:slackLink}]},{channel:"C234"});
  expect(contradictory.execute("event_record",{items:[first]})).toContain("rejected");
  expect(contradictory.outcome("").status).not.toBe("success");
});

function setup(fixture:LibraryFixture,complete:IntakeProvider["complete"]) {
  fixture.store.preferences.save({...fixture.store.preferences.read(),intakeProvider:destination.provider,intakeModel:destination.model,intakeThinking:destination.thinking});
  const {store}=fixture;
  const agent=store.assistant.saveAgent({...initial,paused:false,dreaming:false});
  const state={available:true,connection,notifications:0,opened:"",language:"ja" as "ja"|"en"};
  const provider={complete,accountRevision:1,intakeConnections:async()=>[state.connection],models:async()=>[{...destination,levels:[destination.thinking]}]};
  const coordinator=new IntakeCoordinator(store,provider,{
    language:()=>state.language,available:()=>state.available,changed:(_,added)=>{ if (added) state.notifications++; },open:url=>{state.opened=url;return true;},
  });
  const api=coordinator.requests();
  return {coordinator,api,provider,state,agent,input:{...draft,agent}};
}

function recordMessage(input:Completion) {
  input.beforeSend!();
  input.external!.intake!.observe("list_messages",{failed:false,input:{},result:{structuredContent:gmail}});
  return input.tools!.execute("event_record",{items:[example]});
}

test("prompt-only checks use the written criteria without a second sender or importance filter",async()=>{
  using fixture=new LibraryFixture();
  const prompt="Collect every routine status update, even if it needs no reply.";
  const calls:Completion[]=[];
  const {api,input,agent,coordinator}=setup(fixture,async request=>{
    calls.push(request);
    await recordMessage(request);
    return "Done";
  });
  const id=await api.saveIntake({...input,rule:{...input.rule,prompt,domains:["unrelated.example"]}});
  await coordinator.tick();
  expect(calls[0]?.prompt).toContain(prompt);
  expect(calls[0]?.prompt).not.toContain("explicitly addressed");
  expect(calls[0]?.system).not.toContain("worth attention");
  expect(await api.intakeHistory({agent,id})).toMatchObject([{added:1,status:"success"}]);
});

test("only a recognized, complete listing advances the durable lower bound, including an empty listing",async()=>{
  for (const [result,success] of [
    [{content:[{type:"text",text:"invalid response"}]},false],
    [{structuredContent:{}},false],[{structuredContent:{items:"invalid"}},false],
    [{structuredContent:{items:[null]}},false],[{structuredContent:{items:[{}]}},false],
    [{structuredContent:{messages:[],nextPageToken:"more"}},false],
    [{structuredContent:{messages:[],ok:false}},false],
    [{structuredContent:{messages:[]}},true],[{structuredContent:{items:[]}},true],
    [{content:[{type:"text",text:'{"resultSizeEstimate":0}'}]},true],
  ] as const) {
    using fixture=new LibraryFixture();
    const {api,input,agent,coordinator}=setup(fixture,async request=>{
      request.external!.intake!.observe("list_messages",{input:{},failed:false,result});
      return "Done";
    });
    const id=await api.saveIntake(input);
    const started=Date.now()+100;
    await coordinator.tick(started);
    const [run]=await api.intakeHistory({agent,id});
    expect(run.status==="success").toBe(success);
    expect(fixture.reopen().tasks.intake.get(agent,id).since).toBe(success ? started : started-86400000);
  }
});

test("forged sender and unobserved IDs never reach the inbox or advance the source",async()=>{
  using fixture=new LibraryFixture();
  const {api,input,agent,coordinator}=setup(fixture,async request=>{
    request.external!.intake!.observe("list_messages",{input:{},failed:false,result:{structuredContent:{items:[{id:"abc",sender:"a@other.test"}]}}});
    for (const key of ["abc","def"]) expect(await request.tools!.execute("event_record",{items:[{...example,key}]})).toContain("rejected");
    return "Done";
  });
  const id=await api.saveIntake({...input,rule:{...input.rule,domains:["example.org"]}});
  const started=Date.now()+100;
  await coordinator.tick(started);
  const store=fixture.reopen();
  expect(store.tasks.intake.get(agent,id).since).toBe(started-86400000);
  expect(store.tasks.inbox(agent).tasks).toHaveLength(0);
});

test("automatic intake language stays consistent if display preferences change during a read",async()=>{
  using fixture=new LibraryFixture();
  const systems:string[]=[];
  const {agent,coordinator,api,input,state}=setup(fixture,async request=>{
    systems.push(request.system);
    state.language="en";
    await recordMessage(request);
    return "Done";
  });
  const {tasks}=fixture.store;
  await api.saveIntake(input);
  await coordinator.tick();
  expect(systems[0]).toContain("Start this conversation in 日本語");
  expect(tasks.inbox(agent).tasks[0].prompt).toBe("取り込み: Gmail");
});

test("a fresh isolated run uses only the approved connector, model and event tool; source action is resolved on the main side",async()=>{
  using fixture=new LibraryFixture();
  const calls:Completion[]=[];
  const {agent,coordinator,api,state,input}=setup(fixture,async request=>{
    calls.push(request);
    expect(await request.external!.review("list_messages",{})).toBe(true);
    await recordMessage(request);
    return "private status";
  });
  const id=await api.saveIntake(input);
  fixture.store.assistant.saveModels(agent,{unattended:{expected:null,choice:{provider:"another",model:"other"}}});
  expect(await api.intakeSources({agent})).toMatchObject([{id,enabled:true,revision:1}]);
  state.available=false;
  await coordinator.tick();
  expect(calls).toHaveLength(0);
  state.available=true;
  await Promise.all([coordinator.tick(),coordinator.tick()]);
  expect(calls).toHaveLength(1);
  expect(calls[0]).toMatchObject({...destination,background:true,external:{service:mail,intake:{registration:connection.registration}}});
  expect(calls[0].tools?.definitions.map(tool=>tool.name)).toEqual(["event_record"]);
  expect(calls[0].system).toContain(initial.soul);
  expect(state.notifications).toBe(1);
  const task=fixture.store.tasks.inbox(agent).tasks[0].id;
  await api.openIntakeItem({agent,task});
  expect(state.opened).toBe(link);
  await api.changeIntake({id,agent,revision:1,action:"run"});
  await coordinator.tick();
  expect(calls).toHaveLength(2);
  expect(calls[1].prompt).not.toContain("private status");
  expect(state.notifications).toBe(1);
  expect(await api.intakeHistory({agent,id})).toMatchObject([{added:0},{added:1}]);
  const [latest]=await api.intakeHistory({agent,id});
  expect(latest).toMatchObject({toolCount:2,detailsCount:0});
  const target={agent,id,run:latest.id};
  expect(await api.intakeToolCalls(target)).toEqual([
    {ordinal:1,name:"mcp__gmail__list_messages",failed:false,hasDetails:false},
    {ordinal:2,name:"event_record",failed:false,hasDetails:false},
  ]);
  expect(()=>api.intakeToolDetails({...target,ordinal:2})).toThrow();
});

test("opted-in intake exposes one tool at a time, records failures and clears details without dropping suggestions",async()=>{
  using fixture=new LibraryFixture();
  const {agent,coordinator,api,input}=setup(fixture,async request=>{
    await recordMessage(request);
    await request.tools!.execute("event_record",{items:[]});
    request.external!.intake!.observe("get_message",{input:{id:"abc123"},failed:true,result:undefined});
    return "partial";
  });
  const id=await api.saveIntake({...input,keepToolDetails:true});
  await coordinator.tick();
  const [run]=await api.intakeHistory({agent,id});
  expect(run).toMatchObject({toolCount:4,detailsCount:4,added:1,status:"failed"});
  const target={agent,id,run:run.id};
  const calls=await api.intakeToolCalls(target);
  expect(calls.map(call=>call.failed)).toEqual([false,false,true,true]);
  expect(JSON.stringify([run,calls])).not.toContain(example.sender);
  expect(JSON.parse((await api.intakeToolDetails({...target,ordinal:1})).result!)).toEqual(gmail);
  expect(JSON.parse((await api.intakeToolDetails({...target,ordinal:2})).input)).toEqual({items:[example]});
  expect((await api.intakeToolDetails({...target,ordinal:4})).result).toBeNull();
  await api.clearIntakeToolDetails(target);
  expect(await api.intakeHistory({agent,id})).toEqual([{...run,detailsCount:0}]);
  expect(await api.intakeToolCalls(target)).toEqual(calls.map(call=>({...call,hasDetails:false})));
  expect(()=>api.intakeToolDetails({...target,ordinal:2})).toThrow();
  expect(fixture.reopen().tasks.inbox(agent).tasks[0].preview).toBe(example.note);
});

test("recording, agent settings, credentials, stop and removal fence a late reply even if the provider ignores cancellation",async()=>{
  for (const change of ["recording","agent","account","service","removed","stop","delete","pause"] as const) {
    using fixture=new LibraryFixture();
    const started=Promise.withResolvers<AbortSignal>(),finish=Promise.withResolvers<string>();
    const {agent,coordinator,api,state,provider,input}=setup(fixture,async(request,signal)=>{
      await recordMessage(request);
      started.resolve(signal);
      return finish.promise;
    });
    const id=await api.saveIntake(input);
    const task=coordinator.tick();
    const signal=await started.promise;
    const harnessRevisions={Pi:provider.accountRevision,Codex:0,Claude:0};
    Object.assign(provider,{harnessRevisions});
    harnessRevisions.Claude=++provider.accountRevision;
    coordinator.recheck();
    expect(signal.aborted).toBe(false);
    coordinator.serviceChanged(connection.host,slack);
    coordinator.serviceChanged("another.cloud.databricks.com",mail);
    expect(signal.aborted).toBe(false);
    coordinator.servicesSaved({host:connection.host,services:[mail]});
    coordinator.servicesSaved({host:"another.cloud.databricks.com",services:[]});
    expect(signal.aborted).toBe(false);
    if (change==="removed") coordinator.servicesSaved({host:connection.host,services:[slack]});
    else if (change==="service") coordinator.serviceChanged(connection.host,mail.toUpperCase());
    else if (change==="recording") state.available=false;
    else if (change==="account") harnessRevisions.Pi=++provider.accountRevision;
    else if (change==="agent") fixture.store.assistant.saveAgent({...fixture.store.assistant.agent(agent),paused:true});
    else await api.changeIntake({id,agent,revision:1,action:change});
    coordinator.recheck();
    expect(signal.aborted).toBe(true);
    finish.resolve("obsolete");
    await task;
    expect(fixture.store.tasks.counts().total).toBe(0);
    if (change!=="delete") expect((await api.intakeHistory({agent,id}))[0].status).toBe("stopped");
  }
});

test("re-registration, model mismatch, and policy restrictions cannot create unattended permissions",async()=>{
  using fixture=new LibraryFixture();
  const {coordinator,agent,api,state,input}=setup(fixture,async request=>{
    await recordMessage(request);
    state.connection={...connection,registration:"replacement"};
    return "finished";
  });
  const {preferences}=fixture.store;
  preferences.save({...preferences.read(),intakeThinking:"max"});
  await expect(api.saveIntake(input)).rejects.toThrow("モデル");
  preferences.save({...preferences.read(),intakeThinking:"low"});
  const id=await api.saveIntake(input);
  await coordinator.tick();
  expect(await api.intakeSources({agent})).toMatchObject([{enabled:false,last:{status:"disconnected"}}]);
  expect(state.notifications).toBe(0);
  await expect(api.saveIntake({...input,previous:{id,revision:2}})).rejects.toThrow(unavailableSource);
  fixture.store.assistant.saveAgent({...fixture.store.assistant.agent(agent),workerDenied:["*"]});
  await expect(api.saveIntake({...input,connection:state.connection})).rejects.toThrow("外部サービス");
});

test("every run is isolated: Bot identity and memory, never Home, a selected chat or a legacy route",async()=>{
  using fixture=new LibraryFixture();
  const {assistant,tasks}=fixture.store;
  const calls:Completion[]=[];
  const {api,agent,input,coordinator}=setup(fixture,async request=>{
    calls.push(request);
    await recordMessage(request);
    return "run summary";
  });
  const target={scope:"agent",id:agent} as const;
  const thread=assistant.append(target,undefined,"user","Project Phoenix");
  assistant.append(target,undefined,"user","private dialogue");
  const legacy={...input.rule,route:{runsIn:{thread},resultsTo:"home"}} as IntakeRule;
  const id=await api.saveIntake({...input,rule:legacy});
  await coordinator.tick();
  const [request]=calls;
  expect(request!.system).toContain(initial.soul);
  expect(request!.system).toContain(initial.memory);
  expect(request!.cwd).toBe(assistant.home(agent).path);
  expect(request!.system+request!.prompt).not.toContain("Project Phoenix");
  expect(request!.system+request!.prompt).not.toContain("private dialogue");
  expect(request!.tools!.definitions.map(tool=>tool.name)).toEqual(["event_record"]);
  expect(tasks.signals.list(agent,0,10)).toMatchObject([{kind:"incoming",note:example.note}]);
  expect(fixture.reopen().tasks.intake.get(agent,id).rule).not.toHaveProperty("route");
});

test("a Dahlia connector exposes only its allowed read tools and event_record, and records what it read",async()=>{
  using fixture=new LibraryFixture();
  const dir=mkdtempSync(join(tmpdir(),"dahlia-intake-"));
  const script=`for await (const line of console) {
    const {id,method,params}=JSON.parse(line);
    if (id==null) continue;
    const read={readOnlyHint:true};
    const result=method==="initialize" ? {protocolVersion:params.protocolVersion,capabilities:{tools:{}},serverInfo:{name:"mail",version:"1"}} :
      method==="tools/list" ? {tools:[{name:"list_messages",annotations:read,inputSchema:{type:"object"}},{name:"send_message",inputSchema:{type:"object"}}]} : {structuredContent:${JSON.stringify(gmail)},content:[]};
    console.log(JSON.stringify({jsonrpc:"2.0",id,result}));
  }`;
  await Bun.write(join(dir,".claude.json"),JSON.stringify({mcpServers:{gmail:{command:process.execPath,args:["-e",script]}}}));
  const vault=()=>{ const data=new Map<string,string>(); return {get:async(key:string)=>data.get(key) ?? null,set:async(key:string,value:string)=>{data.set(key,value);},remove:async(key:string)=>data.delete(key)}; };
  const keys=vault();
  const registry=connections(dir,"",()=>false,dir,new Databricks(dir,withTokenLock,vault()),keys);
  const [candidate]=await registry.handlers.importCandidates({source:"Claude"});
  const draft=await registry.handlers.importDraft(candidate!);
  const {servers:[server]}=await registry.handlers.connections({action:"import",source:"Claude",digest:candidate!.digest,draft:{...draft,name:"google-drive"}});
  const calls:Completion[]=[];
  try {
    const {agent,input,provider,state}=setup(fixture,async request=>{
      calls.push(request);
      const names=request.tools!.definitions.map(tool=>tool.name);
      expect(names).toHaveLength(2);
      expect(names).toContain("event_record");
      await request.tools!.execute(names.find(name=>name!=="event_record")!,{});
      expect(await request.tools!.execute("event_record",{items:[example]})).toContain('"added":1');
      return "done";
    });
    const coordinator=new IntakeCoordinator(fixture.store,provider,{available:()=>state.available,changed:()=>coordinator.recheck(),open:()=>true},{...registry,environment:async()=>({})});
    const api=coordinator.requests();
    provider.intakeConnections=async()=>{throw new Error("Gateway offline");};
    const catalog=await api.intakeConnections({agent});
    expect(catalog.partial).toBe(true);
    const dahlia=catalog.connections.find(item=>item.registration===server!.id)!;
    expect(dahlia).toEqual({host:"dahlia",service:"gmail",registration:server!.id,origin:server!.source,displayName:"google-drive",server:"dahlia_google_drive"});
    provider.intakeConnections=async()=>[state.connection];
    const {assistant}=fixture.store;
    assistant.saveAgent({...assistant.agent(agent),workerDenied:["mcp__dahlia_google_drive__list_messages"]});
    expect((await api.intakeConnections({agent})).connections).not.toContainEqual(dahlia);
    await expect(api.saveIntake({...input,connection:dahlia})).rejects.toThrow(unavailableSource);
    assistant.saveAgent({...assistant.agent(agent),workerDenied:[]});
    const id=await api.saveIntake({...input,connection:{...dahlia,origin:"Codex",displayName:"unverified"}});
    expect((await api.intakeSources({agent})).find(item=>item.id===id)?.connection).toMatchObject({origin:"Dahlia",displayName:"google-drive"});
    assistant.saveAgent({...assistant.agent(agent),workerDenied:["mcp__dahlia_google_drive__list_messages"]});
    await coordinator.tick();
    expect(calls).toHaveLength(0);
    expect((await api.intakeHistory({agent,id}))[0]?.status).toBe("failed");
    expect((await api.intakeSources({agent})).find(row=>row.id===id)?.enabled).toBe(true);
    assistant.saveAgent({...assistant.agent(agent),workerDenied:[]});
    await api.changeIntake({agent,id,revision:1,action:"run"});
    await coordinator.tick();
    expect(calls).toHaveLength(1);
    expect(calls[0]!.external).toBeUndefined();
    const [run]=await api.intakeHistory({agent,id});
    expect(calls[0]!.piSession).toEqual({id:run!.id,history:[]});
    expect(run).toMatchObject({status:"success",added:1});
    expect((await api.intakeToolCalls({agent,id,run:run!.id})).map(call=>call.name)).toEqual(["mcp__dahlia_google_drive__list_messages","event_record"]);
    const started=Promise.withResolvers<void>(),finish=Promise.withResolvers<void>();
    const remove=keys.remove;
    keys.remove=async()=>{ started.resolve(); await finish.promise; throw new Error("Keychain unavailable"); };
    const pending=registry.handlers.connections({action:"remove",id:server!.id});
    await started.promise;
    await api.changeIntake({agent,id,revision:1,action:"run"});
    await coordinator.tick();
    finish.resolve();
    await expect(pending).rejects.toThrow("Keychain unavailable");
    keys.remove=remove;
    expect((await api.intakeHistory({agent,id}))[0]?.status).toBe("failed");
    expect((await api.intakeSources({agent})).find(row=>row.id===id)?.enabled).toBe(true);
    expect((await api.intakeConnections({agent})).connections).toContainEqual(dahlia);
    const {servers:[replacement]}=await registry.handlers.connections({action:"edit",id:server!.id,draft:{...draft,name:"personal"}});
    expect((await api.intakeSources({agent})).find(row=>row.id===id)?.connection.displayName).toBe("google-drive");
    await registry.handlers.connections({action:"remove",id:replacement!.id});
    await api.changeIntake({agent,id,revision:1,action:"run"});
    await coordinator.tick();
    expect(calls).toHaveLength(1);
    expect((await api.intakeHistory({agent,id}))[0]).toMatchObject({status:"disconnected"});
    expect((await api.intakeSources({agent})).find(row=>row.id===id)).toMatchObject({enabled:false,connection:{displayName:"google-drive"}});
  } finally { rmSync(dir,{recursive:true,force:true}); }
});

test("accepting a verified intake item cannot publish the original email again",async()=>{
  using fixture=new LibraryFixture();
  const {api,agent,input,coordinator}=setup(fixture,async request=>{
    await recordMessage(request);
    return "done";
  });
  await api.saveIntake(input);
  await coordinator.tick();
  const {tasks}=fixture.store;
  expect(tasks.signals.list(agent,0,10)).toHaveLength(1);
  const {id,revision}=tasks.inbox(agent).tasks[0]!;
  tasks.reply({agent,id,revision,action:"accept"});
  tasks.finish(tasks.claim()!,{kind:"suggestion",body:"Confirm?"});
  expect(tasks.signals.list(agent,0,10)).toEqual([]);
  expect(tasks.signals.due(Date.now())).toEqual([]);
});

for (const token of ["second-secret",""]) test("imported intake disconnects on credential "+(token ? "replacement" : "removal"),async()=>{
  using fixture=new LibraryFixture();
  const dir=mkdtempSync(join(tmpdir(),"dahlia-env-"));
  const data=new Map<string,string>();
  const keys={get:async(key:string)=>data.get(key) ?? null,set:async(key:string,value:string)=>{data.set(key,value);},remove:async(key:string)=>data.delete(key)};
  const load=()=>connections(dir,"",()=>false,dir,new Databricks(dir,withTokenLock,keys),keys);
  try {
    await Bun.write(join(dir,".codex/config.toml"),'[mcp_servers.gmail]\nurl="https://example.invalid/mcp"\nbearer_token_env_var="MAIL_TOKEN"\n[mcp_servers.gmail.env_http_headers]\nX-Account="ACCOUNT"');
    const registry=load();
    const [candidate]=await registry.handlers.importCandidates({source:"Codex"});
    await registry.handlers.connections({action:"import",source:"Codex",digest:candidate!.digest});
    let called=false;
    const {agent,input,provider}=setup(fixture,async()=>{called=true;return "";});
    provider.intakeConnections=async()=>[];
    const vars={MAIL_TOKEN:"first-secret",ACCOUNT:"one",OTHER:"before"};
    const coordinator=()=>new IntakeCoordinator(fixture.store,provider,{available:()=>true,changed:()=>{},open:()=>false},
      {...load(),environment:async()=>vars});
    const api=coordinator().requests();
    const [binding]=(await api.intakeConnections({agent})).connections;
    expect(binding).toBeDefined();
    const id=await api.saveIntake({...input,connection:binding!,keepToolDetails:true});
    expect(JSON.stringify([binding,...data.values(),await Bun.file(join(dir,"connections.json")).json()])).not.toContain(vars.MAIL_TOKEN);
    vars.OTHER="after";
    const restarted=coordinator();
    const current=async()=>(await restarted.requests().intakeConnections({agent})).connections[0]!;
    expect(await current()).toEqual(binding);
    vars.ACCOUNT="two";
    expect(await current()).not.toEqual(binding);
    vars.ACCOUNT="one";
    vars.MAIL_TOKEN=token;
    expect(await current()).not.toEqual(binding);
    await restarted.tick();
    expect(called).toBe(false);
    expect(fixture.store.tasks.intake.get(agent,id)).toMatchObject({enabled:false,keepToolDetails:false});
  } finally { rmSync(dir,{recursive:true,force:true}); }
});
