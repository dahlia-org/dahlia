import { expect, test } from "bun:test";
import { acceptsSender, initialRule, intakeChanged, intakeRequest, intakeToolPageSize, normalizeRule, selectionCriteria } from "../src/contract/intake";
import { intakeKind } from "../src/contract/gateway";
import { initial } from "./fixtures/agent-conversation";
import { LibraryFixture } from "./fixtures/library";

const connection={host:"fixture.cloud.databricks.com",service:"system.ai.gmail",registration:"first"};
const destination={provider:"fixture",model:"model",thinking:"high" as const};
const now=Date.now();
const hour=3600000;
const draft={connection,enabled:true,rule:initialRule(connection.service)};
const item={key:"1",note:"Review the proposed date.",occurred:now,url:"https://mail.google.com/mail/u/0/#all/1"};
const success={status:"success" as const,observed:3,items:[item],response:"One suggestion"};

function setup(fixture:LibraryFixture) {
  fixture.store.preferences.save({...fixture.store.preferences.read(),intakeProvider:destination.provider,intakeModel:destination.model,intakeThinking:destination.thinking});
  const {tasks,assistant}=fixture.store;
  const agent=assistant.saveAgent({...initial,paused:false});
  const id=tasks.intake.save({agent,...draft},now);
  return {agent,id,revision:1};
}

test("overlapping rules share message IDs within a Bot and registration only",()=>{
  using fixture=new LibraryFixture();
  const {agent}=setup(fixture);
  const {intake,signals}=fixture.store.tasks;
  expect(intake.finish(intake.begin(now)!,success,now)).toBe(1);
  intake.save({agent,...draft,rule:{...draft.rule,name:"Also important"}},now);
  expect(intake.finish(intake.begin(now)!,success,now)).toBe(0);
  intake.save({agent,...draft,connection:{...connection,registration:"second"}},now);
  expect(intake.finish(intake.begin(now)!,success,now)).toBe(1);
  expect(signals.list(agent,0,10)).toMatchObject([1,2].map(()=>({kind:"incoming",service:connection.service,key:item.key})));
});

test("blank Slack and Gmail rules provide selection instructions without widening access",()=>{
  const slack="system.ai.slack";
  const rule=normalizeRule(slack,initialRule(slack));
  const prompt=intakeRequest(slack,rule);
  expect(prompt).toContain("Only mentions and DMs");
  expect(prompt).toContain("Select Slack messages");
  expect(prompt).toContain("event_record");
  expect(prompt).toContain("event inbox");
  expect(()=>normalizeRule(slack,{...rule,scope:"all"})).toThrow();
  const filtered=normalizeRule(slack,{...rule,scope:"all",conditions:[{field:"text",operator:"contains",value:"Incident"}]});
  expect(intakeRequest(slack,filtered)).toContain("Incident");
  const mail=intakeRequest(connection.service,draft.rule);
  expect(mail).toContain("Select emails");
  expect(mail).toContain("To or Cc");
  const custom=intakeRequest(slack,{...rule,instructions:"Only customer A"});
  expect(custom).toContain("Only customer A");
  expect(custom).not.toContain("Select Slack messages");
  expect(custom).toContain("event_record");
});

test("source type, direct mail, sender alternatives, channel scope and preview share one normalized rule",()=>{
  for (const name of ["web_search","google_drive","google_calendar"]) expect(intakeKind(`system.ai.${name}`)).toBeUndefined();
  const rule=normalizeRule(connection.service,{...draft.rule,senders:[" A@Other.com ","a@other.com"],domains:["@Example.org"]});
  expect(rule.senders).toEqual(["a@other.com"]);
  expect(rule.domains).toEqual(["example.org"]);
  expect(acceptsSender(rule,"A@Other.com")).toBe(true);
  expect(acceptsSender(rule,"b@a.example.org")).toBe(true);
  expect(acceptsSender(rule,"a@notexample.org")).toBe(false);
  expect(acceptsSender(rule,undefined)).toBe(false);
  expect(intakeRequest(connection.service,rule)).toContain("To or Cc");
  expect(intakeRequest(connection.service,rule)).toContain(" OR ");
  const slack="system.ai.slack";
  expect(()=>normalizeRule(slack,{...rule,scope:"all"})).toThrow();
  expect(normalizeRule(slack,{...rule,scope:"all",include:[" #daily "],exclude:["#chatter"]})).toMatchObject({include:["daily"],exclude:["chatter"],senders:[]});
  expect(normalizeRule(slack,{...rule,scope:"mentions",include:["#daily"]}).include).toEqual([]);
  expect(()=>normalizeRule("custom.ai.notes",rule)).toThrow();
  expect(()=>normalizeRule(connection.service,{...rule,minutes:0})).toThrow();
});

test("crash, failed reads and the 20-item cap do not narrow the original interval; duplicates cost no slots",()=>{
  using fixture=new LibraryFixture();
  const target=setup(fixture);
  const first=fixture.store.tasks.intake.begin(now)!;
  const since=now-24*hour;
  expect(first.source.since).toBe(since);
  expect(fixture.store.tasks.intake.begin(now+hour)).toBeUndefined();
  const {intake}=fixture.reopen().tasks;
  expect(intake.history(target)[0]?.status).toBe("stopped");
  const second=intake.begin(now+hour)!;
  expect(second.prompt).toBe(first.prompt);
  intake.finish(second,{...success,status:"failed",items:[]},now+hour);
  const third=intake.begin(now+2*hour)!;
  expect(third.prompt).toBe(first.prompt);
  const items=Array.from({length:20},(_,index)=>({...item,key:String(index)}));
  expect(intake.finish(third,{...success,items},now+2*hour)).toBe(20);
  expect(intake.list(target.agent)[0]).toMatchObject({since,last:{status:"limit",added:20}});
  const fourth=intake.begin(now+3*hour)!;
  expect(intake.finish(fourth,{...success,items:[item,{...item,key:"20"}]},now+4*hour)).toBe(1);
  expect(intake.list(target.agent)[0]).toMatchObject({since:fourth.started,last:{status:"success",added:1}});
  expect(fixture.reopen().tasks.counts().total).toBe(21);
});

test("selected items appear once as local suggestions, with no unattended second model call or cross-agent access",()=>{
  using fixture=new LibraryFixture();
  const target=setup(fixture);
  fixture.store.preferences.save({...fixture.store.preferences.read(),intakeProvider:destination.provider,intakeModel:destination.model,intakeThinking:destination.thinking});
  const {tasks,assistant}=fixture.store;
  const other=assistant.saveAgent({...initial,name:"Other"});
  const {intake}=tasks;
  const attempt=intake.begin(now)!;
  expect(intake.finish(attempt,success,now)).toBe(1);
  expect(intake.finish(attempt,success,now)).toBe(0);
  expect(tasks.claim()).toBeNull();
  const task=tasks.inbox(target.agent).tasks[0]!;
  expect(task).toMatchObject({notice:"suggestion",status:"completed",preview:item.note,executionModel:destination,hasIntakeLink:true});
  expect(tasks.events({agent:target.agent,filter:"incoming"}).events[0]).toMatchObject({id:task.id,kind:"mail",mailService:connection.service,title:item.note});
  expect(intake.items.link(target.agent,task.id)).toBe(item.url);
  expect(intake.items.link(other,task.id)).toBeUndefined();
  expect(()=>intake.history({...target,agent:other})).toThrow(intakeChanged);
  tasks.reply({id:task.id,agent:task.agent,revision:task.revision,action:"accept"});
  expect(tasks.claim()?.runMode).toBe("manual");
  intake.change({...target,action:"delete"},now);
  expect(intake.list(target.agent)).toHaveLength(0);
  expect(tasks.inbox(target.agent).tasks).toHaveLength(1);
  expect(tasks.inbox(target.agent).tasks[0]?.hasIntakeLink).toBe(false);
  expect(tasks.events({agent:target.agent,filter:"incoming"}).events[0]?.title).toBe(item.note);
});

test("editing or pausing fences stale attempts and stale editors, keeps checkpoints and forbids rebinding",()=>{
  using fixture=new LibraryFixture();
  const target=setup(fixture);
  const {intake}=fixture.store.tasks;
  const attempt=intake.begin(now)!;
  const edit={...draft,agent:target.agent,previous:target};
  expect(()=>intake.save({...edit,connection:{...connection,registration:"second"}},now)).toThrow(intakeChanged);
  intake.save(edit,now);
  expect(intake.finish(attempt,success,now)).toBe(0);
  expect(()=>intake.save(edit,now)).toThrow(intakeChanged);
  const current=intake.begin(now)!;
  expect(current.source.since).toBe(attempt.source.since);
  intake.change({...target,revision:2,action:"pause"},now);
  expect(intake.finish(current,success,now)).toBe(0);
  expect(intake.begin(now+hour)).toBeUndefined();
  expect(intake.history(target).map(run=>run.status)).toEqual(["stopped","stopped"]);
});

test("tool pages survive a crash, are owner scoped and reject late writes or clearing an active check",()=>{
  using fixture=new LibraryFixture();
  fixture.store.preferences.save({...fixture.store.preferences.read(),intakeProvider:destination.provider,intakeModel:destination.model,intakeThinking:destination.thinking});
  const {assistant,tasks:{intake}}=fixture.store;
  const agent=assistant.saveAgent({...initial,paused:false});
  const other=assistant.saveAgent({...initial,name:"Another"});
  const id=intake.save({...draft,agent,keepToolDetails:true},now);
  const another=intake.save({...draft,agent,enabled:false},now);
  const attempt=intake.begin(now)!;
  const target={agent,id,run:attempt.id};
  const observation={input:{query:"new"},result:{content:[{type:"text",text:"a message"}]},failed:false};
  for (let index=0;index<=intakeToolPageSize;index++) intake.logTool(attempt,"list",observation,false);
  expect(intake.tools.list(target)).toHaveLength(intakeToolPageSize);
  expect(intake.tools.list({...target,after:intakeToolPageSize})).toMatchObject([{ordinal:intakeToolPageSize+1}]);
  expect(()=>intake.tools.clear(target)).toThrow(intakeChanged);
  const recovered=fixture.reopen().tasks.intake;
  expect(()=>recovered.logTool(attempt,"late",observation,false)).toThrow(intakeChanged);
  expect(recovered.history(target)[0]).toMatchObject({status:"stopped",toolCount:intakeToolPageSize+1});
  for (const wrong of [{...target,agent:other},{...target,id:another},{...target,run:id}]) {
    expect(()=>recovered.tools.list(wrong)).toThrow(intakeChanged);
    expect(()=>recovered.tools.details({...wrong,ordinal:1})).toThrow(intakeChanged);
    expect(()=>recovered.tools.clear(wrong)).toThrow(intakeChanged);
  }
  expect(recovered.tools.details({...target,ordinal:1}).result).toContain("a message");
  recovered.change({agent,id,revision:1,action:"pause"},now+1);
  expect(recovered.get(agent,id).keepToolDetails).toBe(false);
  recovered.change({agent,id,revision:2,action:"delete"},now+2);
  expect(()=>recovered.tools.list(target)).toThrow(intakeChanged);
});

test("each tool field is capped on a UTF-8 boundary and excludes protocol metadata and non-text parts",()=>{
  using fixture=new LibraryFixture();
  fixture.store.preferences.save({...fixture.store.preferences.read(),intakeProvider:destination.provider,intakeModel:destination.model,intakeThinking:destination.thinking});
  const {assistant,tasks:{intake}}=fixture.store;
  const agent=assistant.saveAgent({...initial,paused:false});
  const id=intake.save({...draft,agent,keepToolDetails:true},now);
  const attempt=intake.begin(now)!;
  const long="日本語🌸".repeat(8000);
  const input={_meta:{session:"omit"},headers:{Authorization:"omit"},access_token:"omit",query:long};
  const result={_meta:{other:"omit"},content:[{type:"image",data:"omit"},{type:"text",text:JSON.stringify({apiKey:"omit",message:long})}]};
  intake.logTool(attempt,"search",{input,result,failed:false},false);
  const details=intake.tools.details({agent,id,run:attempt.id,ordinal:1});
  expect(details).toMatchObject({inputTruncated:true,resultTruncated:true});
  for (const field of [details.input,details.result!]) {
    expect(field).not.toContain("omit");
    expect(field).not.toContain("�");
    expect(field).toContain("日本語🌸");
    expect(Buffer.byteLength(field)).toBeLessThanOrEqual(65536);
    expect(Buffer.byteLength(field)).toBeGreaterThan(65532);
  }
});

test("all sources read the shared model at start, preserving running work, history and pending cursors",()=>{
  using fixture=new LibraryFixture();
  const target=setup(fixture);
  const {preferences,assistant,tasks:{intake}}=fixture.store;
  const agent=assistant.saveAgent({...initial,name:"Other",paused:false});
  const id=intake.save({...draft,agent},now);
  const first=intake.begin(now)!;
  expect(first.source.id).toBe(target.id);
  preferences.save({...preferences.read(),intakeProvider:"",intakeModel:"",intakeThinking:""});
  expect(intake.finish(first,success,now)).toBe(1);
  expect(intake.begin(now)).toBeUndefined();
  expect(intake.get(agent,id)).toMatchObject({enabled:true,since:null,due:now});
  expect(()=>intake.change({agent,id,action:"run",revision:1},now)).toThrow("モデル");
  const next={provider:"other",model:"small",thinking:"low"} as const;
  preferences.save({...preferences.read(),intakeProvider:next.provider,intakeModel:next.model,intakeThinking:next.thinking});
  const second=intake.begin(now)!;
  expect(second.source).toMatchObject({id,destination:next});
  intake.finish(second,success,now);
  expect(intake.begin(now+hour)?.source).toMatchObject({id:target.id,destination:next});
  expect(intake.history(target).map(run=>run.destination)).toEqual([next,destination]);
});

test("editable prompts express Slack scope, exclusions and each condition without run instructions",()=>{
  const draft={...initialRule("slack"),scope:"channel" as const,include:["#team","#news"],exclude:["#random"],
    conditions:[{field:"text",operator:"contains",value:"error"},{field:"sender",operator:"equals",value:"alex"},
      {field:"text",operator:"excludes",value:"resolved"},{field:"channel",operator:"startsWith",value:"te"}] as const};
  const rule=normalizeRule("slack",{...draft,conditions:[...draft.conditions]});
  const ja=selectionCriteria("slack",rule,"ja").join("\n");
  for (const part of ["#team","#news","#random","除","すべて", "本文に \"error\" を含む","送信者が \"alex\" と一致","含まない","で始まる"]) expect(ja).toContain(part);
  expect(ja).not.toContain("event_record");
  expect(ja).not.toContain("Source:");
  expect(selectionCriteria("slack",rule,"en").join("\n")).toContain('text contains "error"');
  const dm=normalizeRule("slack",{...initialRule("slack"),scope:"group_dm",people:["alex","sam"]});
  expect(selectionCriteria("slack",dm,"ja").join("\n")).toContain("@alex、@sam が全員");
});

test("editable mail filters preserve sender alternatives, default selection and custom criteria",()=>{
  const draft={...initialRule(connection.service),direct:false,senders:["a@company.org"],domains:["example.org"]};
  const rule=normalizeRule(connection.service,draft);
  const ja=selectionCriteria(connection.service,rule,"ja").join("\n");
  expect(ja).toContain("a@company.org");
  expect(ja).toContain("または");
  expect(ja).toContain("example.org");
  expect(ja).toContain("期限の変更");
  expect(ja).not.toContain("To");
  const en=selectionCriteria(connection.service,{...rule,instructions:"Renewals only"},"en").join("\n");
  expect(en).toContain(" OR ");
  expect(en).toContain("Renewals only");
  expect(en).not.toContain("need my reply");
  expect(en).not.toContain("event_record");
});

test("adding a display origin to an old registration does not repeat a delivered message",()=>{
  using fixture=new LibraryFixture();
  const {agent,id}=setup(fixture);
  const {intake}=fixture.store.tasks;
  intake.change({agent,id,revision:1,action:"delete"},now);
  const direct={...connection,host:"dahlia"};
  for (const origin of [undefined,connection.host]) {
    intake.save({agent,...draft,connection:{...direct,origin}},now);
    expect(intake.finish(intake.begin(now)!,success,now)).toBe(origin ? 0 : 1);
  }
});
