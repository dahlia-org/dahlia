import { expect, test } from "bun:test";
import { initialRule, intakeChanged, unavailableSource } from "../src/contract/intake";
import type { Completion } from "../src/contract/provider";
import { IntakeCoordinator } from "../src/main/intake/coordinator";
import { installPackageHome } from "../src/platform/agent-install";
import { parsePackage } from "../src/storage/agent-package/contents";
import { encodeDefinition, type Definition, type Source } from "../src/storage/agent-package/definition";
import { exportPlan } from "../src/storage/agent-package/export";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const connection={host:"fixture.cloud.databricks.com",service:"system.ai.gmail",registration:"registration-A"};
const replacement={...connection,host:"second.cloud.databricks.com",registration:"registration-B"};
const slack={...connection,service:"system.ai.slack",registration:"registration-C"};
const destination={provider:"fixture",model:"private-model",thinking:"high" as const};
const assignment={connection};

function selectModel(fixture:LibraryFixture) {
  fixture.store.preferences.save({...fixture.store.preferences.read(),intakeProvider:destination.provider,intakeModel:destination.model,intakeThinking:destination.thinking});
}
const now=Date.now();
const first:Source={id:"source-0",name:"Requests",kind:"mcp",service:"mail",connector:"mail",intervalMinutes:17,
  instructions:"Check deadlines",options:{addressedOnly:true,allowedDomains:["example.org"]}};
const second={...first,id:"news",name:"News",options:{addressedOnly:false}};

async function install(fixture:LibraryFixture,sources:Source[]=[first,second],tools:Definition["tools"]={denied:[],workers:{denied:[]}}) {
  const definition:Definition={schemaVersion:2,id:"fixture",version:"1.0",identity:{name:"Updates",summary:{en:"Monitor"},avatar:"M1",color:"purple"},
    connectors:[{id:"mail",name:"Email",kind:"mcp",required:true,purpose:{en:"Requests",ja:"依頼"}}],
    tools,skills:[],views:[],automation:{sources,schedules:[]}};
  const contents=parsePackage(new Map([["bot.json",encodeDefinition(definition)],["SOUL.md",new TextEncoder().encode("Check for requests.")]]));
  const name=`Updates ${fixture.store.assistant.agents().length+1}`;
  return installPackageHome(fixture.root,contents.files,id=>fixture.store.assistant.installPackage(id,{contents,name,language:"ja",selected:[]}));
}

function target(fixture:LibraryFixture,agent:string) {
  const {id,expected}=fixture.store.tasks.intake.connectors(agent)[0];
  return {agent,connector:id,expected};
}

function snapshot(fixture:LibraryFixture,agent:string) {
  return exportPlan(fixture.store.assistant,agent).finish(new Map()).definition;
}

test("assigning all sources is explicit and atomic, preserves non-preset frequencies, and cannot reinterpret mail as Slack",async()=>{
  using fixture=new LibraryFixture();
  const agent=await install(fixture);
  const {intake}=fixture.store.tasks;
  expect(intake.list(agent)).toEqual([]);
  expect(snapshot(fixture,agent).automation.sources).toEqual([first,second]);
  const request=target(fixture,agent);
  expect(()=>intake.assign({...request,assignment:{connection:slack}},now)).toThrow();
  expect(intake.list(agent)).toEqual([]);
  intake.assign({...request,assignment},now);
  expect(()=>intake.assign({...request,assignment:null},now)).toThrow(intakeChanged);
  expect(()=>intake.assign({...target(fixture,agent),assignment},now)).toThrow();
  expect(fixture.reopen().tasks.intake.list(agent)).toMatchObject([
    {enabled:false,connection,rule:{name:first.name,direct:true,minutes:17,domains:["example.org"]}},
    {enabled:false,connection,rule:{name:second.name,direct:false,minutes:17,domains:[]}},
  ]);
  const invalid=await install(fixture,[first,{...second,options:{allowedDomains:["!"]}}]);
  expect(()=>fixture.store.tasks.intake.assign({...target(fixture,invalid),assignment},now)).toThrow();
  expect(fixture.store.tasks.intake.list(invalid)).toEqual([]);
});

test("unassign fences a running check and stale editors; replacement retains user rules but not cursors, grants or history",async()=>{
  using fixture=new LibraryFixture();
  selectModel(fixture);
  const agent=await install(fixture);
  const {assistant,tasks:{intake}}=fixture.store;
  assistant.saveAgent({...assistant.agent(agent),paused:false});
  intake.assign({...target(fixture,agent),assignment},now);
  const original=intake.list(agent)[0];
  const stale=target(fixture,agent);
  const rule={...original.rule,name:"Custom",minutes:45,senders:["private@example.net"],instructions:"Updates only"};
  intake.save({...original,previous:original,rule,enabled:true,keepToolDetails:true},now);
  expect(JSON.stringify(snapshot(fixture,agent))).not.toContain("keepToolDetails");
  const attempt=intake.begin(now)!;
  expect(()=>intake.assign({...stale,assignment:null},now)).toThrow(intakeChanged);
  expect(intake.current(attempt)).toBe(true);
  intake.assign({...target(fixture,agent),assignment:null},now+1);
  expect(intake.current(attempt)).toBe(false);
  expect(intake.history(original)[0].status).toBe("stopped");
  const unbound=intake.get(agent,original.id);
  expect(unbound.binding?.state).toBe("unbound");
  expect(unbound.keepToolDetails).toBe(false);
  expect(()=>intake.save({...unbound,previous:unbound,enabled:true},now)).toThrow(intakeChanged);
  intake.save({...unbound,previous:unbound,rule:{...rule,name:"While offline"}},now);
  expect(snapshot(fixture,agent).automation.sources[0].name).toBe("While offline");
  intake.assign({...target(fixture,agent),assignment:{connection:replacement}},now+2);
  const [old,,current]=intake.list(agent);
  expect(old.binding?.state).toBe("retired");
  expect(()=>intake.save({...old,previous:old,enabled:true},now)).toThrow(intakeChanged);
  expect(current).toMatchObject({connection:replacement,enabled:false,keepToolDetails:false,since:null,rule:{...rule,name:"While offline"}});
  expect(intake.history(current)).toEqual([]);
  expect(intake.begin(now+3)).toBeUndefined();
  intake.change({...old,action:"delete"},now);
  expect(snapshot(fixture,agent).automation.sources.map(item=>item.name)).toEqual(["While offline","News"]);
  intake.change({...current,action:"delete"},now);
  expect(snapshot(fixture,agent).automation.sources.map(item=>item.id)).toEqual(["news"]);
  expect(fixture.reopen().tasks.intake.connectors(agent)[0].sources).toEqual([{name:"News",minutes:17}]);
});

test("portable intake includes manual sources and channel rules, not local service IDs, models, senders, progress or history",async()=>{
  using fixture=new LibraryFixture();
  selectModel(fixture);
  const agent=await install(fixture);
  const {intake}=fixture.store.tasks;
  intake.assign({...target(fixture,agent),assignment},now);
  const source=intake.list(agent)[0];
  const pending=exportPlan(fixture.store.assistant,agent);
  intake.save({...source,previous:source,rule:{...source.rule,senders:["private@example.net"]}},now);
  expect(()=>pending.finish(new Map())).toThrow("変更");
  const id=intake.save({agent,connection:slack,enabled:false,rule:{...initialRule(slack.service),scope:"all",
    instructions:"Check messages",conditions:[{field:"channel",operator:"equals",value:"team"},{field:"sender",operator:"equals",value:"private@example.net"}],include:["team"],exclude:["random"]}},now);
  const exported=snapshot(fixture,agent);
  expect(exported.automation.sources).toMatchObject([first,second,{id:"source-1",connector:"connector-1",service:"slack",
    options:{conditions:[{field:"channel",operator:"equals",value:"team"}],slackScope:"all",includeChannels:["team"],excludeChannels:["random"]}}]);
  expect(exported.connectors.map(item=>item.id)).toEqual(["mail","connector-1"]);
  for (const value of [agent,id,source.id,connection.service,connection.host,connection.registration,slack.service,slack.registration,
    "private@example.net",destination.model,"senders","since","enabled"]) expect(JSON.stringify(exported)).not.toContain(value);
  const copy=await install(fixture,exported.automation.sources.slice(0,2));
  expect(intake.list(copy)).toEqual([]);
  expect(intake.connectors(copy)[0].configured).toBe(false);
  const original=exported.automation.sources.find(row=>row.service==="slack")!;
  const restored=await install(fixture,[{...original,connector:"mail"}]);
  intake.assign({...target(fixture,restored),assignment:{connection:slack}},now);
  expect(intake.list(restored)[0]).toMatchObject({enabled:false,
    rule:{conditions:[{field:"channel",operator:"equals",value:"team"}]}});
});

test("Slack all needs a portable filter after removing private senders, including on re-export",async()=>{
  using fixture=new LibraryFixture();
  const agent=await install(fixture);
  const {intake}=fixture.store.tasks;
  const sender={field:"sender",operator:"equals",value:"private"} as const;
  const rule={...initialRule(slack.service),scope:"all" as const,conditions:[sender]};
  intake.save({agent,connection:slack,enabled:false,rule},now);
  expect(()=>snapshot(fixture,agent)).toThrow("送信者以外");
  const previous=intake.list(agent)[0];
  const text={field:"text",operator:"contains",value:"error"} as const;
  intake.save({...previous,previous,rule:{...rule,conditions:[sender,text]}},now);
  const portable=snapshot(fixture,agent).automation.sources.find(row=>row.service==="slack")!;
  expect(portable.options.conditions).toEqual([text]);
  const copy=await install(fixture,[{...portable,connector:"mail"}]);
  intake.assign({...target(fixture,copy),assignment:{connection:slack}},now);
  const bound=intake.list(copy)[0];
  expect(bound.rule.conditions).toEqual([text]);
  intake.save({...bound,previous:bound,rule},now);
  expect(()=>snapshot(fixture,copy)).toThrow("送信者以外");
});

test("Slack group DM targets stay local while the trigger type survives package import",async()=>{
  using fixture=new LibraryFixture();
  const agent=await install(fixture);
  const {intake}=fixture.store.tasks;
  intake.save({agent,connection:slack,enabled:false,rule:{...initialRule(slack.service),scope:"group_dm",people:["@private-user"]}},now);
  const source=snapshot(fixture,agent).automation.sources.find(row=>row.service==="slack")!;
  expect(JSON.stringify(source)).not.toContain("private-user");
  const restored=await install(fixture,[{...source,connector:"mail"}]);
  intake.assign({...target(fixture,restored),assignment:{connection:slack}},now);
  expect(intake.list(restored)[0]).toMatchObject({enabled:false,rule:{scope:"group_dm"}});
});

test("assignment checks live registration and stops work on detach even after access is restricted",async()=>{
  using fixture=new LibraryFixture();
  selectModel(fixture);
  const agent=await install(fixture);
  const {assistant,tasks:{intake}}=fixture.store;
  assistant.saveAgent({...assistant.agent(agent),paused:false});
  const started=Promise.withResolvers<AbortSignal>(),finish=Promise.withResolvers<string>();
  const provider={intakeConnections:async()=>[{...connection,server:"gmail"}],models:async()=>[{...destination,levels:[destination.thinking]}],
    complete:async(_:unknown,signal:AbortSignal)=>{started.resolve(signal);return finish.promise;}};
  const coordinator=new IntakeCoordinator(fixture.store,provider,{available:()=>true,open:()=>false,changed:()=>{}});
  const api=coordinator.requests();
  const request=target(fixture,agent);
  await expect(api.assignIntake({...request,assignment:{connection:replacement}})).rejects.toThrow(unavailableSource);
  await api.assignIntake({...request,assignment});
  const source=intake.list(agent)[0];
  await api.saveIntake({...source,previous:source,enabled:true});
  const checking=coordinator.tick();
  const signal=await started.promise;
  assistant.saveAgent({...assistant.agent(agent),workerDenied:["*"]});
  await api.assignIntake({...target(fixture,agent),assignment:null});
  expect(signal.aborted).toBe(true);
  finish.resolve("late");
  await checking;
  expect(intake.history(source)[0].status).toBe("stopped");
  expect(intake.connectors(agent)[0].connection).toBeUndefined();
});

test("intake intersects the registered namespace, package allowlist and both worker deny lists",async()=>{
  using fixture=new LibraryFixture();
  selectModel(fixture);
  const {assistant,tasks:{intake}}=fixture.store;
  const tools={allowed:["event_record","mcp__gmail__list_*"],denied:["*private"],workers:{denied:["*archive"]}};
  const agent=await install(fixture,[first],tools);
  assistant.saveAgent({...assistant.agent(agent),paused:false,workerDenied:["mcp__gmail__list_drafts"]});
  let inspected=false;
  const provider={intakeConnections:async()=>[{...connection,server:"gmail"}],models:async()=>[{...destination,levels:[destination.thinking]}],
    async complete({external}:Completion) {
      const names=["list_inbox","list_private","list_archive","list_drafts","read","list_inbox\n"];
      expect(external!.intake!.filterTools(names)).toEqual(["list_inbox"]);
      for (const name of names) expect(await external!.review(name,{})).toBe(name==="list_inbox");
      expect(()=>external!.intake!.observe("list_private",{input:{},result:{},failed:false})).toThrow();
      assistant.saveAgent({...assistant.agent(agent),workerDenied:["list_*","mcp__gmail__*"]});
      await expect(external!.review("list_inbox",{})).rejects.toThrow();
      expect(()=>external!.intake!.filterTools(names)).toThrow();
      inspected=true;
      return "stale";
    }};
  const coordinator=new IntakeCoordinator(fixture.store,provider,{available:()=>true,open:()=>false,changed:()=>{}});
  const api=coordinator.requests();
  await api.assignIntake({...target(fixture,agent),assignment});
  const source=intake.list(agent)[0];
  await api.saveIntake({...source,previous:source,enabled:true});
  await coordinator.tick();
  expect(inspected).toBe(true);
  expect(intake.history(source)[0].status).toBe("stopped");
  assistant.saveAgent({...assistant.agent(agent),workerDenied:["event_*"]});
  const current=intake.list(agent)[0];
  expect(()=>api.changeIntake({...current,action:"run"})).toThrow("event_record");
  expect(current.enabled).toBe(false);
  const paused=current;
  await expect(api.saveIntake({...paused,enabled:true,previous:paused})).rejects.toThrow("event_record");
  await api.saveIntake({...paused,rule:{...paused.rule,name:"Paused"},previous:paused});
  expect(intake.list(agent)[0].rule.name).toBe("Paused");
  const disabled=await install(fixture,[first],{...tools,allowed:[]});
  await expect(api.assignIntake({...target(fixture,disabled),assignment})).rejects.toThrow("event_record");
});

test("standalone sources reopen without losing their checkpoint or becoming package sources",()=>{
  using fixture=new LibraryFixture();
  selectModel(fixture);
  const agent=fixture.store.assistant.saveAgent({...initial,paused:false});
  const {intake}=fixture.store.tasks;
  const id=intake.save({...assignment,agent,rule:initialRule(connection.service),enabled:true},now);
  const attempt=intake.begin(now)!;
  intake.finish(attempt,{status:"success",items:[],observed:1,response:"done"},now+1);
  const reopened=fixture.reopen().tasks.intake;
  expect(reopened.get(agent,id)).toMatchObject({since:now,enabled:true,keepToolDetails:false,connection});
  expect(reopened.get(agent,id).binding).toBeUndefined();
  expect(reopened.history({agent,id})[0]).toMatchObject({response:"done",toolCount:0,detailsCount:0});
});

test("a prompt-only intake rule survives restart and a paused package round trip",async()=>{
  using fixture=new LibraryFixture();
  const agent=await install(fixture,[]);
  const prompt="Select project launch announcements even when they are sent to a mailing list.";
  fixture.store.tasks.intake.save({agent,connection,enabled:false,rule:{...initialRule(connection.service),prompt,domains:["old.example"]}},now);
  const {intake}=fixture.reopen().tasks;
  expect(intake.list(agent)[0]?.rule).toMatchObject({prompt,domains:[]});
  const [source]=snapshot(fixture,agent).automation.sources;
  expect(source).toMatchObject({instructions:prompt,options:{naturalLanguage:true}});
  await expect(install(fixture,[{...source!,connector:"mail",options:{naturalLanguage:true,
    conditions:[{field:"subject",operator:"contains",value:"Invoice"}]}}])).rejects.toThrow();
  const copy=await install(fixture,[{...source!,connector:"mail"}]);
  intake.assign({...target(fixture,copy),assignment},now);
  expect(intake.list(copy)[0]).toMatchObject({enabled:false,rule:{prompt,domains:[]}});
});
