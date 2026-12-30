import { expect, test } from "bun:test";
import type { CalendarEntry, CalendarRange } from "../src/contract/calendar";
import { calendarTools } from "../src/main/calendar-actions/tools";
import { ToolReviews } from "../src/main/tool-reviews";
import { initial } from "./fixtures/agent-conversation";
import { calendarChat as setup, entry, model, personal } from "./fixtures/calendar-chat";
import { LibraryFixture } from "./fixtures/library";

const list="calendar_event_list", detail="calendar_event_get", busy="calendar_freebusy_query";

test("each calendar result awaits its own preview, uses the thread model and shares only the reviewed snapshot",async()=>{
  using fixture=new LibraryFixture();
  const ranges:CalendarRange[]=[];
  let current=entry;
  const {begin,api,reply}=setup(fixture,async range=>{ranges.push(range!);return [current];});
  const {input,tools,review,decide,state}=await begin();
  expect(input).toMatchObject(model);
  expect(JSON.stringify(input)).not.toMatch(/Planning|Room A|Alex|PrivateID/);
  let resolved=false;
  const pending=Promise.resolve(tools.execute(list,{})).then(text=>{resolved=true;return JSON.parse(text);});
  const preview=await review();
  expect(resolved).toBeFalse();
  expect(preview).toMatchObject({action:"list",source:"mac",destination:"test / special",events:[{title:"Planning"}]});
  expect(JSON.stringify(preview)).not.toMatch(/Room A|Alex|PrivateID|CalendarID|SeriesID|meet.google/);
  expect(()=>api.reviewTool({...personal,thread:"other",review:preview.id,allow:true})).toThrow();
  await expect(Promise.resolve(tools.execute(busy,{}))).rejects.toThrow();
  current={...entry,title:"Changed"};
  await decide(preview.id);
  expect(()=>decide(preview.id)).toThrow();
  const approved=await pending;
  expect(approved.events[0].title).toBe("Planning");
  const {event_id,calendar_id,provider,start}=approved.events[0];
  const single=tools.execute(detail,{event_id,calendar_id,provider,start});
  const card=await review();
  expect(card).toMatchObject({action:"get",event:{title:"Changed",participants:"Alex",location:"Room A",description:entry.description}});
  await decide(card.id);
  expect(JSON.parse(await single).event).toMatchObject({title:"Changed",participants:"Alex",meeting_url:entry.url});
  expect(ranges).toHaveLength(2);
  expect(ranges[1]!.to-ranges[1]!.from).toBe(4*86400000);
  reply.reject(new Error("offline"));
  await Bun.sleep(0);
  expect((await state()).failure).toMatchObject({status:"failed"});
  expect((await state()).failure?.retry).toBeUndefined();
});

test("busy times remain title-free on both sides of approval and a denial blocks further calls",async()=>{
  using fixture=new LibraryFixture();
  const {tools,review,decide,finish}=await setup(fixture).begin({id:fixture.id});
  const pending=tools.execute(busy,{});
  const card=await review();
  expect(card).toMatchObject({action:"busy",busy:[{start:entry.start,end:entry.end}]});
  await decide(card.id);
  const result=await pending;
  expect(JSON.parse(result).busy).toHaveLength(1);
  expect(JSON.stringify([card,result])).not.toMatch(/Planning|Alex|Room A|PrivateID|meet.google/);
  const declined=tools.execute(list,{});
  await decide((await review()).id,false);
  expect(JSON.parse(await declined)).toEqual({success:false,approval:"declined",error:"Declined. Do not retry."});
  await expect(Promise.resolve(tools.execute(busy,{}))).rejects.toThrow();
  await finish();
});

for (const change of ["calendar","selection","reset","connection","default","agent","interrupt","finished"] as const) {
  test(`no calendar data leaves a stale preview after ${change}`,async()=>{
    using fixture=new LibraryFixture();
    const {assistant,preferences}=fixture.store;
    const agent=assistant.saveAgent({...initial,unattended:{expected:null,choice:model}});
    const {begin,calendar,provider}=setup(fixture);
    const {tools,review,decide,interrupt,finish}=await begin({id:agent,scope:"agent"});
    const result=Promise.resolve(tools.execute(list,{})).catch(()=>"cancelled");
    const {id}=await review();
    if (change==="calendar") preferences.save({...preferences.read(),calendarSource:"google"});
    if (change==="selection") preferences.save({...preferences.read(),calendarSelection:{mac:["other"],google:["primary"]}});
    if (change==="reset") calendar.reset();
    if (change==="connection") Object.defineProperty(provider,"accountRevision",{value:2});
    if (change==="default") assistant.saveModels(agent,{unattended:{expected:model,choice:null}});
    if (change==="agent") assistant.saveAgent({...assistant.agent(agent),soul:"New"});
    if (change==="interrupt") await interrupt();
    if (change==="finished") await finish();
    if (change==="interrupt" || change==="finished") expect(()=>decide(id)).toThrow();
    else await decide(id);
    const response=await result;
    expect(response).not.toMatch(/Planning|PrivateID|Alex|Room A/);
    if (response!=="cancelled") expect(JSON.parse(response).success).toBeFalse();
    await finish();
  });
}

test("invalid requests and changed sources never open stale previews; read failures do not disclose provider errors",async()=>{
  using fixture=new LibraryFixture();
  const read=Promise.withResolvers<CalendarEntry[]>();
  let reads=0;
  const {begin,calendar}=setup(fixture,async()=>{
    if (++reads===1) throw new Error("PrivateID");
    return read.promise;
  });
  const {tools,state,finish}=await begin();
  await expect(Promise.resolve(tools.execute(list,{unknown:true}))).rejects.toThrow();
  expect(JSON.parse(await tools.execute(list,{from:"invalid"})).success).toBeFalse();
  expect(reads).toBe(0);
  expect(await tools.execute(list,{})).not.toContain("PrivateID");
  const pending=tools.execute(list,{});
  calendar.reset();
  read.resolve([entry]);
  expect(JSON.parse(await pending).success).toBeFalse();
  expect((await state()).review).toBeUndefined();
  expect(JSON.parse(await tools.execute(list,{})).success).toBeFalse();
  expect(reads).toBe(2);
  await finish();
});

test("interrupt aborts the calendar read and suppresses a late result",async()=>{
  using fixture=new LibraryFixture();
  const read=Promise.withResolvers<CalendarEntry[]>();
  let active:AbortSignal|undefined;
  const {begin}=setup(fixture,async(_,signal)=>{active=signal;return read.promise;});
  const {tools,state,interrupt,finish}=await begin();
  const pending=Promise.resolve(tools.execute(list,{})).catch(()=>"cancelled");
  await interrupt();
  expect(active?.aborted).toBeTrue();
  read.resolve([entry]);
  expect(await pending).toBe("cancelled");
  expect((await state()).review).toBeUndefined();
  await finish();
});

test("calendar tools are absent for disabled, programmatic, external and worker conversations",async()=>{
  for (const mode of ["disabled","programmatic","external","worker"]) {
    using fixture=new LibraryFixture();
    const {store}=fixture;
    const unavailable=async()=>{ throw new Error("Unexpected Apple calendar operation"); };
    const {api,reply,received}=setup(fixture,undefined,{calendars:unavailable,prepare:unavailable,commit:unavailable});
    const question={...personal,prompt:"Check"};
    reply.resolve("Done");
    if (mode==="worker") {
      const id=store.assistant.saveAgent({...initial,paused:false,unattended:{expected:null,choice:model}});
      store.tasks.assign({agent:id,prompt:"Task"});
      store.tasks.finish(store.tasks.claim()!,{body:"Report"});
      const thread=store.tasks.inbox(id).tasks[0]!.thread!;
      await api.sendChat({id,scope:"agent",prompt:"Check",thread});
    } else if (mode==="programmatic") await api.generate({...question,operation:"chat"});
    else if (mode==="external") await api.sendChat({...question,external:{host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"}});
    else {
      store.preferences.save({...store.preferences.read(),calendar:false});
      await api.sendChat(question);
    }
    const {tools}=await received.promise;
    if (mode==="disabled") expect(tools?.definitions.filter(tool=>tool.name.startsWith("calendar_")).map(tool=>tool.name)).toEqual([]);
    else expect(tools).toBeUndefined();
    await Bun.sleep(0);
  }
});

test("calendar sharing names the Unity workspace and service and refuses an unresolved route",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  const {calendar}=setup(fixture);
  const selected={provider:"Pi",model:`unity-${crypto.randomUUID()}`};
  store.preferences.save({...store.preferences.read(),...selected});
  const signal=AbortSignal.timeout(3000);
  const reviews=new ToolReviews(signal,()=>{});
  const context={store,thread:"",target:personal,defaults:selected,selected,signal,reviews,beforeSend:()=>{}};
  const source=calendar.conversationSource()!;
  expect(calendarTools(context,source)).toBeUndefined();
  const calendarRoute={host:"demo.cloud.databricks.com",service:"system.ai.test"};
  const pending=calendarTools({...context,calendarRoute},source)!.tools.execute(list,{});
  await Bun.sleep(0);
  expect(reviews.current).toMatchObject({destination:`Dahlia / ${calendarRoute.host} / ${calendarRoute.service}`});
  reviews.decide(reviews.current!.id,false);
  await pending;
});

test("calendar reads respect the agent package allowlist and denylist",()=>{
  using fixture=new LibraryFixture();
  const {calendar}=setup(fixture);
  const {signal}=new AbortController();
  const policy={allowed:[list,detail],denied:[detail],workers:{denied:[]}};
  const agent={...initial,bundle:{skills:[],tools:policy}};
  const result=calendarTools({store:fixture.store,agent,thread:"",target:personal,defaults:model,selected:model,signal,
    reviews:new ToolReviews(signal,()=>{}),beforeSend:()=>{}},calendar.conversationSource()!);
  expect(result!.tools.definitions.map(tool=>tool.name)).toEqual([list]);
});
