import { expect, test } from "bun:test";
import { initialRule, intakeRequest, normalizeRule } from "../src/contract/intake";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const daily={trigger:"daily",minutes:540,prompt:"Plan my day"} as const;
const now=new Date(2026,10,9,8).getTime();
const hour=3600000;

test("a timezone-only reschedule notifies the list once without running a job",()=>{
  using fixture=new LibraryFixture();
  const schedules=fixture.store.tasks.personal;
  const previous=process.env.TZ ?? Intl.DateTimeFormat().resolvedOptions().timeZone;
  try {
    process.env.TZ="Asia/Tokyo";
    const at=new Date(2026,10,9,8).getTime();
    schedules.save(daily,at);
    process.env.TZ="Asia/Singapore";
    const updates:number[]=[];
    const notify=()=>updates.push(schedules.list()[0]!.due!);
    expect(schedules.claim(at,notify)).toBeUndefined();
    expect(schedules.claim(at,notify)).toBeUndefined();
    expect(updates).toEqual([at+2*hour]);
  } finally {
    process.env.TZ=previous;
  }
});

test("each personal occurrence gets a fresh unread chat, coalesces missed days and survives a restart",async()=>{
  using fixture=new LibraryFixture();
  fixture.store.tasks.personal.save(daily,now);
  const store=fixture.reopen();
  const schedules=store.tasks.personal;
  const {service}=assistantService(store,async request=>{
    request.beforeSend?.();
    expect(request.model).toBe("mock");
    expect(request.cwd).toBeUndefined();
    expect(request.tools).toBeUndefined();
    return "Plan ready";
  });
  expect(schedules.claim(now)).toBeUndefined();
  const due=now+hour;
  const threads=new Set<string>();
  for (const time of [due,due+72*hour]) {
    const job=schedules.claim(time)!;
    expect(job.prompt).toBe(daily.prompt);
    expect(schedules.claim(time)).toBeUndefined();
    const thread=await service.runPersonalSchedule(job.prompt);
    schedules.finish(job.id,thread);
    expect(schedules.claim(time)).toBeUndefined();
    expect(schedules.list()[0]).toMatchObject({status:"done",thread,due:time+24*hour});
    threads.add(thread);
  }
  expect(threads.size).toBe(2);
  expect(store.assistant.threads({scope:"personal",id:""}).filter(item=>item.unreadReply)).toHaveLength(2);
  expect(store.assistant.agents()).toHaveLength(0);
});

test("personal schedules validate triggers and allow pause, resume, edit and removal without replaying an interrupted run",()=>{
  using fixture=new LibraryFixture();
  const schedules=fixture.store.tasks.personal;
  expect(()=>schedules.save({...daily,trigger:"started"},now)).toThrow();
  expect(()=>schedules.save({...daily,trigger:"cron",minutes:0,cron:"bad"},now)).toThrow();
  expect(()=>schedules.save({...daily,at:now},now)).toThrow();
  schedules.save({...daily,trigger:"cron",minutes:0,cron:"0 9 * * 1-5"},now);
  const first=schedules.list()[0]!;
  schedules.change({...first,action:"pause"},now);
  expect(schedules.claim(now+hour)).toBeUndefined();
  expect(()=>schedules.save({...daily,previous:first},now)).toThrow();
  schedules.change({...schedules.list()[0]!,action:"resume"},now);
  schedules.save({...daily,at:now+hour,previous:schedules.list()[0]!},now);
  expect(schedules.claim(now+hour)?.id).toBe(first.id);
  const restored=fixture.reopen().tasks.personal;
  expect(restored.list()[0]).toMatchObject({status:"failed",due:null});
  expect(restored.claim(now+2*hour)).toBeUndefined();
  restored.change({...restored.list()[0]!,action:"delete"});
  expect(restored.list()).toBeEmpty();
});

test("filters are service-specific and legacy actions stay out of intake",()=>{
  for (const service of ["gmail","slack"]) {
    const field=service==="gmail" ? "subject" : "channel";
    const legacy={...initialRule(service),action:"Draft a reply"};
    const rule=normalizeRule(service,{...legacy,scope:"joined",
      conditions:[{field,operator:"contains",value:" support "},{field:"sender",operator:"excludes",value:"alex"}]});
    expect(rule).not.toHaveProperty("action");
    const prompt=intakeRequest(service,rule);
    expect(prompt).toContain("ALL");
    expect(prompt).toContain("support");
    expect(prompt).not.toContain("Draft a reply");
    expect(prompt).not.toContain("need my reply");
    expect(()=>normalizeRule(service,{...rule,conditions:[{field,operator:"equals",value:" "}]})).toThrow();
    expect(()=>normalizeRule(service==="gmail" ? "slack" : "gmail",rule)).toThrow();
  }
});

test("Slack triggers distinguish channel posts, direct and group messages without mixing targets",()=>{
  const draft={...initialRule("slack"),people:["@alex","sam"],include:["#support"],exclude:["#social"]};
  const channel=normalizeRule("slack",{...draft,scope:"channel"});
  const prompt=intakeRequest("slack",channel);
  expect(prompt).toContain('Only in these channels: ["support"]');
  expect(prompt).not.toContain("alex");
  expect(prompt).not.toContain("keep mentions");
  for (const scope of ["dm","group_dm"] as const) {
    const rule=normalizeRule("slack",{...draft,scope});
    expect(rule).toMatchObject({include:[],exclude:[],people:["alex","sam"]});
    expect(intakeRequest("slack",rule)).toContain(scope==="dm" ? "Only messages from one of" : "Only group DMs with all of");
    expect(()=>normalizeRule("slack",{...rule,conditions:[{field:"channel",operator:"equals",value:"support"}]})).toThrow();
  }
  expect(intakeRequest("slack",normalizeRule("slack",draft))).toContain("Only mentions and DMs");
});

test("natural language replaces all scope and sender filters but keeps intake boundaries",()=>{
  for (const service of ["slack","gmail"]) {
    const draft={...initialRule(service),instructions:"Previous rule",include:["team"],exclude:["social"],people:["alex"],
      senders:["bob@example.org"],domains:["example.org"],conditions:[{field:"sender" as const,operator:"equals" as const,value:"old"}]};
    const rule=normalizeRule(service,{...draft,prompt:"  Collect only renewal requests  "});
    expect(rule).toMatchObject({minutes:30,prompt:"Collect only renewal requests",senders:[],domains:[],instructions:""});
    expect(rule.conditions).toBeUndefined();
    expect(rule.people).toBeUndefined();
    expect(intakeRequest(service,rule,now).split("\n")).toEqual([
      `Source: ${draft.name} (${service}). Read new incoming items since ${new Date(now).toISOString()}.`,
      "Collect only renewal requests",
      "Use event_record once per selected item to add it to the Bot's event inbox. If nothing matches, record nothing.",
    ]);
    for (const prompt of [" ","x".repeat(32001)]) expect(()=>normalizeRule(service,{...draft,prompt})).toThrow();
  }
});

test("editing a deferred personal automation keeps the pending occurrence and uses the updated prompt",()=>{
  using fixture=new LibraryFixture();
  const schedules=fixture.store.tasks.personal;
  for (const rule of [daily,{...daily,trigger:"cron" as const,minutes:0,cron:"0 9 * * *"},{...daily,at:now+hour}]) {
    schedules.save(rule,now);
    const previous=schedules.list()[0]!;
    schedules.save({...rule,name:"Updated",prompt:"New instructions",previous},now+hour+60000);
    expect(schedules.list()[0].due).toBe(now+hour);
    expect(schedules.claim(now+hour+120000)).toEqual({id:previous.id,prompt:"New instructions"});
    schedules.finish(previous.id);
    expect(schedules.claim(now+hour+120000)).toBeUndefined();
  }
});
