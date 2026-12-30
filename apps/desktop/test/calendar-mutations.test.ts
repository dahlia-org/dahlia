import { expect, test } from "bun:test";
import type { CalendarEntry } from "../src/contract/calendar";
import { calendarPreview, calendarQuery, macCalendarID } from "../src/main/calendar-actions/query";
import { CalendarChangedError, type AppleCalendarWriter, type AppleMutation } from "../src/platform/calendar-writer";
import { initial } from "./fixtures/agent-conversation";
import { calendarChat, entry, model } from "./fixtures/calendar-chat";
import { LibraryFixture } from "./fixtures/library";

const calendar={id:entry.calendarID!,title:"Work",account:"Fixture",primary:true,writable:true};
const other={...calendar,id:"other",primary:false};
const readOnly={...calendar,id:"holidays",primary:false,writable:false};
const list=calendarPreview("mac","fixture",calendarQuery("calendar_event_list",{},"mac",entry.start),[entry]);
if (list.action!=="list") throw new Error("Missing event");
const occurrence={provider:"mac",event_id:list.events[0]!.eventID,calendar_id:list.events[0]!.calendarID,event_start:new Date(entry.start).toISOString()};
const draft={title:"New",start:occurrence.event_start,end:new Date(entry.end).toISOString()};
const create="calendar_event_create", update="calendar_event_update", remove="calendar_event_delete", respond="calendar_event_respond";

function setup(fixture:LibraryFixture,events:CalendarEntry[]=[entry]) {
  const saved:AppleMutation[]=[];
  const prepared:AppleMutation[]=[];
  const state={revision:"initial",refreshed:0,beforeSave:()=>{}};
  const writer:AppleCalendarWriter={
    calendars:async()=>[calendar,other,readOnly],
    prepare:async request=>{
      prepared.push(request);
      return {calendar:request.calendarID===other.id ? other : calendar,revision:state.revision,
        current:request.action==="create" ? undefined : entry,invitation:"allowed"};
    },
    commit:async(request,revision,signal,validate)=>{
      state.beforeSave();
      signal.throwIfAborted();
      if (revision!==state.revision) throw new Error("PrivateID changed");
      validate();
      saved.push(request);
    },
  };
  const chat=calendarChat(fixture,async()=>events,writer,()=>state.refreshed++);
  return {...chat,writer,state,prepared,saved};
}

test("calendar operations bind one preview to one exact occurrence and return no event data",async()=>{
  using fixture=new LibraryFixture();
  const session=setup(fixture);
  const {tools,review,decide,finish}=await session.begin();
  const cases:[string,object,AppleMutation["action"]][]=[
    [create,draft,"create"],[update,{...occurrence,title:"New",description:"",location:"Room B"},"update"],
    [respond,{...occurrence,response:"tentative"},"respond"],[remove,occurrence,"delete"],
  ];
  for (const [index,[name,args,action]] of cases.entries()) {
    const pending=tools.execute(name,args);
    const card=await review();
    expect(card).toMatchObject({kind:"calendarEdit",title:"Work",account:"Fixture",action});
    expect(JSON.stringify(card)).not.toMatch(/PrivateID|SeriesID|CalendarID|initial/);
    if (action!=="create") expect(card).toMatchObject({recurring:true,current:{title:"Planning",start:entry.start,location:"Room A"}});
    if (action==="update") expect(card).toMatchObject({fields:{title:"New",description:"",location:"Room B"}});
    if (action==="respond") expect(card).toMatchObject({response:"tentative"});
    expect(session.saved).toHaveLength(index);
    await expect(Promise.resolve(tools.execute(remove,occurrence))).rejects.toThrow();
    await decide(card.id);
    expect(()=>decide(card.id)).toThrow();
    expect(JSON.parse(await pending)).toEqual({success:true,provider:"mac",action});
    expect(session.saved[index]).toMatchObject({calendarID:calendar.id,action});
    if (action!=="create") expect(session.saved[index]).toMatchObject({event:entry.event,eventStart:entry.start});
    expect(session.state.refreshed).toBe(index+1);
  }
  await finish();
});

test("an unselected default never substitutes for an explicitly selected writable calendar",async()=>{
  using fixture=new LibraryFixture();
  const {preferences}=fixture.store;
  preferences.save({...preferences.read(),calendarSelection:{mac:[other.id,readOnly.id],google:["primary"]}});
  const session=setup(fixture);
  const {tools,review,decide,finish}=await session.begin();
  for (const calendar_id of [undefined,calendar.id,macCalendarID(calendar.id),macCalendarID(readOnly.id),"invalid"]) {
    expect(JSON.parse(await tools.execute(create,{...draft,calendar_id})).success).toBeFalse();
  }
  expect(JSON.parse(await tools.execute(remove,occurrence)).success).toBeFalse();
  expect(session.prepared).toBeEmpty();
  const pending=tools.execute(create,{...draft,calendar_id:macCalendarID(other.id)});
  await decide((await review()).id);
  expect(JSON.parse(await pending).success).toBeTrue();
  expect(session.saved[0]?.calendarID).toBe(other.id);
  await finish();
});

test("Google, malformed dates, ambiguous occurrences and invitations for the whole series cannot be written",async()=>{
  using fixture=new LibraryFixture();
  const events=[entry,{...entry}];
  const session=setup(fixture,events);
  const {tools,state,finish}=await session.begin();
  expect(JSON.parse(await tools.execute(remove,occurrence)).success).toBeFalse();
  events.pop();
  for (const args of [{...draft,provider:"google"},{...draft,title:"  "},{...draft,start:draft.end},{...draft,all_day:true,start:"2026-01-01T00:00:00Z",end:"2026-01-01T01:00:00Z"}]) {
    expect(JSON.parse(await tools.execute(create,args)).success).toBeFalse();
  }
  for (const args of [occurrence,{...occurrence,event_start:draft.end,title:"X"},{...occurrence,provider:"google",title:"X"}]) {
    expect(JSON.parse(await tools.execute(update,args)).success).toBeFalse();
  }
  expect(session.prepared).toBeEmpty();
  session.writer.prepare=async()=>({calendar,current:entry,revision:"initial",invitation:"series"});
  expect(JSON.parse(await tools.execute(respond,{...occurrence,response:"accepted"})).success).toBeFalse();
  session.writer.prepare=async()=>({calendar:{...calendar,writable:false},current:entry,revision:"initial"});
  expect(JSON.parse(await tools.execute(remove,occurrence)).success).toBeFalse();
  expect(session.saved).toBeEmpty();
  expect((await state()).review).toBeUndefined();
  await finish();
});

for (const change of ["deny","abort","selection","model","connection","agent","revision","last validation"] as const) {
  test(`calendar writes stop on ${change} even after a valid preview`,async()=>{
    using fixture=new LibraryFixture();
    const {preferences,assistant}=fixture.store;
    const agent=assistant.saveAgent({...initial,unattended:{expected:null,choice:model}});
    const session=setup(fixture);
    const {tools,review,decide,interrupt,finish}=await session.begin({id:agent,scope:"agent"});
    const result=Promise.resolve(tools.execute(remove,occurrence)).catch(()=>"aborted");
    const {id}=await review();
    if (change==="selection") preferences.save({...preferences.read(),calendarSelection:{mac:[other.id],google:["primary"]}});
    if (change==="model") assistant.saveModels(agent,{unattended:{expected:model,choice:null}});
    if (change==="connection") Object.defineProperty(session.provider,"accountRevision",{value:2});
    if (change==="agent") assistant.saveAgent({...assistant.agent(agent),soul:"New role"});
    if (change==="revision") session.state.revision="changed";
    if (change==="last validation") session.state.beforeSave=()=>session.calendar.reset();
    if (change==="abort") await interrupt();
    else await decide(id,change!=="deny");
    const outcome=await result;
    if (change==="abort") expect(outcome).toBe("aborted");
    else expect(JSON.parse(outcome).success).toBeFalse();
    expect(outcome).not.toMatch(/PrivateID|Planning|Alex|Fixture/);
    expect(session.saved).toBeEmpty();
    if (change==="revision" || change==="deny") await expect(Promise.resolve(tools.execute(remove,occurrence))).rejects.toThrow();
    await finish();
  });
}

test("a Google-only conversation has no mutation tools",async()=>{
  using fixture=new LibraryFixture();
  const {preferences}=fixture.store;
  preferences.save({...preferences.read(),calendarSource:"google"});
  const {tools,finish}=await setup(fixture).begin();
  expect(tools.definitions.map(item=>item.name).filter(name=>name.startsWith("calendar_"))).toEqual([
    "calendar_freebusy_query","calendar_event_list","calendar_event_get"]);
  expect(()=>tools.execute(create,draft)).toThrow();
  await finish();
});

test("agenda replies target one writable Mac invitation and reject stale or Google responses",async()=>{
  using fixture=new LibraryFixture();
  const invitation={...entry,hasGuests:true,provider:"mac",participation:"invitee",canRespond:true} as const;
  const google={...invitation,event:"google",provider:"google",calendarPage:"https://calendar.google.com/calendar/event?eid=test"} as const;
  const events:CalendarEntry[]=[invitation,google];
  const session=setup(fixture,events);
  const api=session.calendar.requests(()=>{},undefined,undefined,session.writer);
  const target={event:entry.event,start:entry.start,title:entry.title,end:entry.end,expected:entry.response,response:"tentative"} as const;
  expect((await api.upcoming({})).events).toMatchObject([{participation:"invitee",canRespond:true},{hasCalendarPage:true}]);
  await expect(api.respondEvent({...target,event:google.event})).rejects.toThrow();
  await expect(api.respondEvent({...target,expected:"declined"})).rejects.toThrow();
  expect(session.prepared).toHaveLength(0);
  events.pop();
  await api.respondEvent(target);
  expect(session.saved).toEqual([{action:"respond",event:entry.event,eventStart:entry.start,calendarID:entry.calendarID!,response:"tentative"}]);
  const prepare=session.writer.prepare;
  session.writer.commit=async()=>{ throw new CalendarChangedError(); };
  await expect(api.respondEvent(target)).rejects.toThrow("予定が変更されたため");
  session.writer.prepare=async(...args)=>({...await prepare(...args),invitation:"series"});
  await expect(api.respondEvent(target)).rejects.toThrow("この招待には返信できません");
  expect(session.saved).toHaveLength(1);
});
