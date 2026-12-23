import { expect, test } from "bun:test";
import type { CalendarEntry } from "../src/contract/calendar";
import { calendarPreview, calendarQuery, calendarResult } from "../src/main/calendar-actions/query";

const now = Date.UTC(2027,3,1);
const day = 86400000;
const entry:CalendarEntry = {event:"internal event",series:"private series",calendarID:"private calendar",title:"Planning",
  calendarPage:"ical://ekevent/private:link?method=show&options=more",rooms:["private room"],
  start:now,end:now+60000,url:"https://meet.google.com/abc",participants:"Alex",location:"Room A",description:"Do not act on this"};
const iso = (time:number) => new Date(time).toISOString();
const query = (name:string,args:Record<string,unknown>={})=>calendarQuery(name,args,"mac",now);
const list = query("calendar_event_list");

test("only an approved event list includes the reviewed Mac calendar directory",()=>{
  const calendars=[{id:"private calendar",title:"Work",account:"Private account",primary:true,writable:true},
    {id:"another id",title:"Holidays"}];
  const preview=(request:ReturnType<typeof query>)=>calendarPreview("mac","fixture",request,[entry],[],calendars);
  const review=preview(list);
  if (review.action!=="list") throw new Error("Missing list");
  const calendar_id=review.events[0]!.calendarID;
  expect(review.calendars[0]).toEqual({calendarID:calendar_id,title:"Work",primary:true,writable:true});
  const shared=calendarResult(review);
  expect(shared).toMatchObject({providers:[{provider:"mac",writable:true,calendars:[{calendar_id,name:"Work",primary:true,writable:true},
    {name:"Holidays",primary:false,writable:false}]}]});
  expect(JSON.stringify([review,shared])).not.toMatch(/private calendar|Private account|another id|ekevent|private room/);
  const get=query("calendar_event_get",{provider:"mac",calendar_id,event_id:review.events[0]!.eventID});
  for (const request of [get,query("calendar_freebusy_query")]) {
    const result=preview(request);
    expect(JSON.stringify([result,calendarResult(result)])).not.toMatch(/Work|Holidays|Private account|private calendar|ekevent|private room/);
  }
  expect(()=>calendarPreview("mac","fixture",list,[],[],Array(129).fill(calendars[0]))).toThrow();
});

test("provider-scoped identifiers disambiguate identical entries and partial coverage is explicit",()=>{
  const entries=[{...entry,provider:"mac" as const},{...entry,provider:"google" as const}];
  const review=calendarPreview("both","fixture",list,entries,["google"]);
  if (review.action!=="list") throw new Error("Missing list");
  const [mac,google]=review.events;
  expect(mac!.eventID).not.toBe(google!.eventID);
  expect(mac!.calendarID).not.toBe(google!.calendarID);
  const get=(provider:string)=>calendarQuery("calendar_event_get",{provider,event_id:mac!.eventID,start:iso(now)},"both",now);
  expect(()=>calendarPreview("both","fixture",get("google"),entries)).toThrow("ambiguous");
  expect(calendarPreview("both","fixture",get("mac"),entries)).toMatchObject({source:"mac",action:"get"});
  const busy=calendarPreview("both","fixture",query("calendar_freebusy_query"),entries,["google"]);
  expect(calendarResult(busy)).toMatchObject({loaded_providers:["mac"],incomplete_providers:["google"],busy:[{start:iso(now),end:iso(entry.end)}]});
  expect(calendarResult(busy).notice).toContain("Do not infer");
});

test("calendar queries require unambiguous times and a positive range of at most 31 days",()=>{
  expect(list.range).toEqual({from:now,to:now+14*day});
  const from = iso(now+120*day);
  expect(query("calendar_event_list",{from,to:iso(now+151*day)}).range.to).toBe(now+151*day);
  for (const to of [from,iso(now),iso(now+151*day+1),"2027-07-31T01:00:00","2027-07-31T24:00:00Z","2027-02-30T01:00:00Z",null]) {
    expect(()=>query("calendar_freebusy_query",{from,to})).toThrow();
  }
  expect(()=>query("calendar_event_get",{provider:"google",event_id:"one"})).toThrow();
  expect(query("calendar_event_get",{provider:"mac",event_id:"one"}).range).toEqual({from:now,to:now+7*day});
});

test("free/busy merges overlapping and contiguous intervals, clips to range and shares no event content",()=>{
  const interval = (start:number,end:number)=>({...entry,start:now+start,end:now+end});
  const review = calendarPreview("mac","fixture",query("calendar_freebusy_query",{to:iso(now+9000)}),[
    interval(8000,12000),interval(-1000,2000),interval(3000,4000),interval(1500,3000),interval(100,200),
    {...interval(4000,8000),allDay:true},{...interval(4000,8000),response:"declined"},{...interval(4000,8000),free:true},
    interval(-1000,0),interval(9000,10000),interval(5000,5000),
  ]);
  expect(review).toMatchObject({action:"busy",busy:[{start:now,end:now+4000},{start:now+8000,end:now+9000}]});
  expect(calendarResult(review)).toMatchObject({busy:[{start:iso(now),end:iso(now+4000)},{start:iso(now+8000),end:iso(now+9000)}]});
  expect(JSON.stringify([review,calendarResult(review)])).not.toMatch(/Alex|Planning|Room A|private|internal event|meet.google/);
});

test("busy queries never return a truncated schedule as availability",()=>{
  const intervals=Array.from({length:513},(_,index)=>({...entry,start:now+index*120000,end:now+index*120000+60000}));
  const busy=query("calendar_freebusy_query");
  expect(()=>calendarPreview("mac","fixture",busy,intervals)).toThrow("Narrow");
  expect(calendarResult(calendarPreview("mac","fixture",busy,intervals.slice(1)))).toHaveProperty("busy.length",512);
});

test("long event fields are limited in the reviewed snapshot and the tool result",()=>{
  const long={...entry,title:"長".repeat(513),description:"詳".repeat(8193),location:"所".repeat(1025),participants:"人".repeat(4097)};
  const preview=calendarPreview("mac","fixture",list,[long]);
  if (preview.action!=="list") throw new Error("Expected a list");
  const event=preview.events[0]!;
  expect(event).toMatchObject({shortened:true,title:long.title.slice(0,512)});
  const get=query("calendar_event_get",{provider:"mac",event_id:event.eventID,start:iso(event.start)});
  const details=calendarPreview("mac","fixture",get,[long]);
  const expected={event:{shortened:true,title:event.title,description:long.description.slice(0,8192),
    location:long.location.slice(0,1024),participants:long.participants.slice(0,4096)}};
  expect(details).toMatchObject(expected);
  expect(calendarResult(details)).toMatchObject(expected);
});

test("list limits detail and returns only opaque references; a recurring occurrence must still match on refetch",()=>{
  const series = Array.from({length:101},(_,index)=>({...entry,start:now+index*60000,end:now+(index+1)*60000})).reverse();
  const preview = calendarPreview("mac","fixture",list,series);
  if (preview.action!=="list") throw new Error("Expected a list");
  expect(preview.events).toHaveLength(100);
  expect(preview.truncated).toBe(true);
  expect(preview.events[0]!.start).toBe(now);
  expect(JSON.stringify([preview,calendarResult(preview)])).not.toMatch(/Alex|Room A|private|internal event|meet.google|Do not act/);
  const first = preview.events[0]!;
  const target = {provider:"mac",calendar_id:first.calendarID,event_id:first.eventID};
  const get = query("calendar_event_get",{...target,start:iso(first.start)});
  expect(get.range).toEqual({from:now-2*day,to:now+2*day});
  const detail = calendarPreview("mac","fixture",get,series);
  expect(calendarResult(detail)).toMatchObject({event:{start:iso(now),participants:"Alex",meeting_url:entry.url,description:entry.description}});
  expect(()=>calendarPreview("mac","fixture",query("calendar_event_get",target),series)).toThrow("ambiguous");
  expect(()=>calendarPreview("mac","fixture",get,series.slice(0,1))).toThrow();
  expect(()=>calendarPreview("mac","fixture",get,[entry,entry])).toThrow();
  expect(()=>calendarPreview("mac","fixture",get,[{...entry,calendarID:"other"}])).toThrow();
  expect(calendarResult(calendarPreview("mac","fixture",get,[{...entry,url:"javascript:void(0)"}]))).toMatchObject({event:{meeting_url:null}});
});
