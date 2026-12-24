import { expect, setSystemTime, test } from "bun:test";
import { Calendar } from "../src/main/calendar";
import { calendarDirectory } from "../src/main/calendar-directory";
import { defaultCalendar, defaultCalendarFilter, type CalendarEntry } from "../src/contract/calendar";
import { conferenceIn } from "../src/platform/conference";
import { appleCalendarPage, calendarPage, googleCalendarPage } from "../src/platform/calendar-page";
import { defaultMeetingLinks, meetingLinkApplications } from "../src/contract/meeting-links";
import { todayAgenda } from "../src/main/tray-agenda";
import { defaultMenuBar } from "../src/contract/appearance";
import { LibraryFixture } from "./fixtures/library";

test("opening a calendar rechecks the enabled sources without listing calendars or requiring events",async()=>{
  const scope = {...defaultCalendar};
  const opened:string[] = [];
  const directory = calendarDirectory(()=>scope, async()=>{throw new Error("Unexpected list");}, async provider=>!!opened.push(provider));
  await expect(directory.openCalendarSource({provider:"mac"})).rejects.toThrow("選択");
  scope.calendar = true;
  await directory.openCalendarSource({provider:"mac"});
  await expect(directory.openCalendarSource({provider:"google"})).rejects.toThrow("選択");
  scope.calendarSource = "google";
  await directory.openCalendarSource({provider:"google"});
  await expect(directory.openCalendarSource({provider:"mac"})).rejects.toThrow("選択");
  scope.calendarSource = "both";
  await directory.openCalendarSource({provider:"mac"});
  await directory.openCalendarSource({provider:"google"});
  await expect(directory.openCalendarSource({provider:"other" as never})).rejects.toThrow("選択");
  expect(opened).toEqual(["mac","google","mac","google"]);
});

test("calendar launch errors never expose launcher output",async()=>{
  for (const launch of [async()=>false, async()=>{throw new Error("private");}, ()=>{throw new Error("private");}]) {
    const directory = calendarDirectory(()=>({...defaultCalendar,calendar:true}),async()=>[],launch);
    await expect(directory.openCalendarSource({provider:"mac"})).rejects.toThrow("カレンダーを開けませんでした。");
  }
});

test("original calendar pages accept only the provider's event addresses",()=>{
  const apple="ical://ekevent/Calendar-1:Event_2?method=show&options=more";
  expect(appleCalendarPage("Calendar-1:Event_2")).toBe(apple);
  expect(calendarPage({provider:"mac",calendarPage:apple})).toBe(apple);
  expect(calendarPage({provider:"google",calendarPage:apple})).toBeUndefined();
  for (const id of [undefined,"","event?x","event/2","event#2","%2f","event\n","a".repeat(1025)]) {
    expect(appleCalendarPage(id)).toBeUndefined();
  }
  for (const link of ["https://www.google.com/calendar/event?eid=abc%3D", "https://calendar.google.com/calendar/u/1/event?eid=abc"]) {
    expect(calendarPage({provider:"google",calendarPage:link})).toBe(link);
    expect(calendarPage({provider:"mac",calendarPage:link})).toBeUndefined();
  }
  for (const link of [undefined,"bad","https://meet.google.com/test","http://www.google.com/calendar/event?eid=abc",
    "https://calendar.google.com.example.com/calendar/event?eid=abc","https://name@www.google.com/calendar/event?eid=abc",
    "https://www.google.com/calendar/event?eid=%20","https://calendar.google.com/url?eid=abc","https://www.google.com/calendar/event"]) {
    expect(googleCalendarPage(link)).toBeUndefined();
  }
});

test("the agenda exposes only page availability and opens the original event separately from joining",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  store.preferences.save({...store.preferences.read(),calendar:true,meetingLinkDefault:"application:test.browser"});
  const start=Date.now()+60_000;
  const page=appleCalendarPage("work:fixture")!;
  const item={event:"id",start,end:start+60_000,title:"Test",series:"",participants:"",url:"https://meet.google.com/test",calendarPage:page};
  const calls:string[][]=[];
  const api=new Calendar(store,async()=>({entries:[item,{...item,event:"other",calendarPage:item.url}],missing:[]}),()=>{},(url,apps)=>{
    calls.push([url,...apps]);
    return calls.length<=2;
  }).requests(()=>{});
  const preview=await api.upcoming({});
  expect(preview.events.map(event=>event.hasCalendarPage)).toEqual([true,undefined]);
  expect(JSON.stringify([preview,await api.eventPreview(item)])).not.toContain(page);
  await api.openCalendarPage(item);
  await api.joinEvent({...item,host:"meet.google.com"});
  await expect(api.openCalendarPage({event:"other",start})).rejects.toThrow("予定を開けません");
  await expect(api.openCalendarPage(item)).rejects.toThrow("予定を開けません");
  expect(calls).toEqual([[page],[item.url,"test.browser"],[page]]);
  expect(store.library.search({query:"Test"}).items).toHaveLength(0);
});

test("incomplete calendars retry pending recordings only within the original start window",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  store.preferences.save({...store.preferences.read(),calendar:true});
  const start=Date.now();
  const item={event:"meeting",start,end:start+600000,series:"",title:"Meeting",url:"",participants:""};
  let ready=false,started=0,skipped=0;
  const calendar=new Calendar(store,async()=>{
    if (Date.now()>start+60000) throw new Error("Unavailable");
    return {entries:ready ? [item] : [],missing:["mac"]};
  },()=>{},()=>true,()=>{started++;},()=>{skipped++;});
  try {
    setSystemTime(start);
    store.library.reserve(item,true);
    store.library.reserve({...item,event:"missing"},true);
    await calendar.remind();
    expect(store.library.reservations()).toHaveLength(2);
    ready=true;
    setSystemTime(start+15000);
    await calendar.remind();
    expect([started,skipped]).toEqual([1,0]);
    setSystemTime(start+61000);
    await expect(calendar.remind()).rejects.toThrow("Unavailable");
    expect(store.library.reservations()).toHaveLength(0);
    expect([started,skipped]).toEqual([1,1]);
  } finally {setSystemTime();}
});

test("meeting link defaults, host boundaries and explicit system overrides produce ordered unique launch targets",()=>{
  const settings = {...defaultMeetingLinks,meetingLinkDefault:"application:test.browser",meetingLinkZoom:"application:us.zoom.xos",
    meetingLinkGoogleMeet:"application:test.browser",meetingLinkTeams:"system",meetingLinkSlack:"application:test.slack"};
  for (const host of ["whereby.com","notzoom.us","zoom.us.example.org","meet.google.com","notteams.microsoft.com"]) {
    expect(meetingLinkApplications(host,settings)).toEqual(["test.browser"]);
  }
  expect(meetingLinkApplications("team.zoom.us",settings)).toEqual(["us.zoom.xos","test.browser"]);
  expect(meetingLinkApplications("slack.com",settings)).toEqual(["test.slack","test.browser"]);
  expect(meetingLinkApplications("teams.microsoft.com",settings)).toEqual([]);
  expect(meetingLinkApplications("zoom.us",defaultMeetingLinks)).toEqual([]);
});

test("joining and opening a linked meeting use the latest choice, await launch and report failure",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const start = Date.now()+60_000;
  const event = {event:"test",series:"",start,end:start+60_000,title:"test",participants:"",url:"https://meet.google.com/test"};
  const calls:string[][] = [];
  const api = new Calendar(store,async()=>({entries:[event],missing:[]}),()=>{},async (url,apps)=>{
    calls.push([url,...apps]);
    return calls.length===1;
  }).requests(()=>{});
  store.preferences.save({...store.preferences.read(),calendar:true,meetingLinkDefault:"application:test.browser"});
  await api.joinEvent({...event,host:"meet.google.com"});
  const id = await api.eventMeeting(event);
  store.preferences.save({...store.preferences.read(),meetingLinkGoogleMeet:"system"});
  await expect(api.openEvent({id})).rejects.toThrow("リンクを開けませんでした");
  expect(calls).toEqual([[event.url,"test.browser"],[event.url]]);
});

test("agenda, previews, reservations and reminders apply the same saved filter", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const start = Date.now() + 45_000;
  const base = {event:"normal", series:"", start, end:start+60_000, title:"会議", participants:"山田", hasGuests:true,
    location:"Room A", description:"internal", url:"https://meet.google.com/abc?token=private"};
  const entries: CalendarEntry[] = [base, {...base, event:"solo", hasGuests:false}, {...base, event:"offline", url:""},
    {...base, event:"declined", response:"declined"}, {...base, event:"unconfirmed", response:"unconfirmed"},
    {...base, event:"away", away:true}, {...base, event:"day", allDay:true}];
  let notices = 0;
  const calendar = new Calendar(store, async () => ({entries,missing:[]}), () => notices++, () => true);
  const api = calendar.requests(() => {});
  const visible = async () => (await api.upcoming({})).events.map(item => item.event);
  store.preferences.save({...store.preferences.read(), calendar:true, reminders:true});
  expect(await visible()).toEqual(["normal", "solo", "offline"]);
  await expect(api.eventPreview(entries[3])).rejects.toThrow("予定が見つかりません");
  await expect(api.autoRecord({...entries[3], enabled:true})).rejects.toThrow();
  await calendar.remind();
  expect(notices).toBe(3);
  store.preferences.save({...store.preferences.read(), includeSolo:false, includeOffline:false, includeAllDay:true, includeAway:true,
    includeDeclined:true, includeUnconfirmed:true});
  expect(await visible()).toEqual(["normal", "declined", "unconfirmed", "away", "day"]);
  await calendar.remind();
  expect(notices).toBe(6);
  await expect(api.autoRecord({...entries[6], enabled:true})).rejects.toThrow();
  const agenda = todayAgenda([entries[6]], defaultMenuBar, start - 1);
  expect(agenda.title).toBe("Dahlia");
  expect(agenda.items[0].label).toBe("終日　会議");
  store.preferences.save({...store.preferences.read(), ...defaultCalendarFilter});
  expect(fixture.reopen().preferences.read()).toMatchObject(defaultCalendarFilter);
});

test("preview and join do not materialize a meeting or expose notes in lists and saved links", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const start = Date.now() + 120_000;
  const entry = {event:"one", series:"", start, end:start+90_000, title:"予定A", participants:"田中", location:"会場A",
    description:"非公開の説明", rooms:["会場A", " 別館 2 ", "別館 2", "  "], url:"https://team.zoom.us/j/1?pwd=private"};
  const opened: string[] = [];
  const api = new Calendar(store, async () => ({entries:[entry],missing:[]}), () => {}, url => !!opened.push(url)).requests(() => {});
  store.preferences.save({...store.preferences.read(), calendar:true});
  const [item] = (await api.upcoming({})).events;
  expect(item.host).toBe("team.zoom.us");
  expect(JSON.stringify(item)).not.toMatch(/private|田中|会場A|非公開|別館/);
  expect(await api.eventPreview(item)).toEqual({participants:"田中", location:"会場A", description:"非公開の説明",rooms:["別館 2"]});
  await api.joinEvent({...item, host:item.host!});
  await expect(api.joinEvent({...item, host:"different.example.org"})).rejects.toThrow();
  await expect(api.joinEvent({...item, host:item.host!, start:start+1})).rejects.toThrow();
  expect(opened).toEqual([entry.url]);
  expect(store.library.search({query:"予定A"}).items).toHaveLength(0);
  const meeting = await api.eventMeeting(item);
  expect(JSON.stringify(store.library.metadata(meeting))).not.toMatch(/会場A|非公開|別館/);
  store.preferences.save({...store.preferences.read(), calendar:false});
  await expect(api.joinEvent({...item, host:item.host!})).rejects.toThrow();
  expect(conferenceIn("https://docs.example.com", "https://sub.slack.com/huddle/T1/C1.")).toBe("https://sub.slack.com/huddle/T1/C1");
  expect(conferenceIn("https://fakezoom.us/ http://zoom.us/ https://user@zoom.us/ https://slack.com/huddles")).toBe("");
});

test("menu bar uses local days, prioritizes ongoing events and exposes only meeting links", () => {
  const now = new Date(2026, 11, 21, 12).getTime();
  const item = {event:"one", series:"", title:"朝会", participants:"private", url:"private", start:now, end:now+60_001};
  const next = {...item, event:"two", title:"次の\n予定", start:now+30_000, end:now+300_000};
  const midnight = new Date(now).setHours(24, 0, 0, 0);
  const events = [next, {...item, start:midnight, end:midnight+60_000}, item, {...item, start:now-1, end:now}];
  const settings = {...defaultMenuBar, menuBarEvents:true};
  const agenda = todayAgenda(events, settings, now);
  expect(todayAgenda([{...item,allDay:true,host:"meet.google.com"}],settings,now).items[0]).toMatchObject({allDay:true,host:"meet.google.com"});
  expect(agenda.title).toBe("朝会 · 終了まで2分");
  expect(agenda.items).toEqual([{event:"one", start:now, label:"12:00　朝会　進行中"},
    {event:"two", start:next.start, label:"12:00　次の 予定"}]);
  expect(todayAgenda(events, settings, next.start).title).toBe("次の 予定 · 終了まで5分");
  expect(todayAgenda([next], {...settings, menuBarTitle:false}, now).title).toBe("まもなく開始");
  expect(todayAgenda([item], {...settings, menuBarCountdown:false}, now).title).toBe("朝会");
  expect(todayAgenda([item], {...settings, menuBarTitle:false, menuBarCountdown:false}, now).title).toBe("Dahlia");
  expect(todayAgenda([{...item, title:"🏳️‍🌈".repeat(25)}], settings, now+2).title).toBe("🏳️‍🌈".repeat(24)+"… · まもなく終了");
  expect(todayAgenda([], settings, now)).toEqual({title:"Dahlia",items:[]});
  const english = todayAgenda(events, settings, now, "en");
  expect(english.title).toBe("朝会 · Ends in 2m");
  expect(english.items[0]?.label).toEndWith("朝会 · In progress");
  expect(todayAgenda([next], settings, now, "en").title).toBe("次の 予定 · Starts soon");
  expect(todayAgenda([{...item, title:"", end:now+3_600_000}], settings, now, "en").title).toBe("Event · Ends in 1h");
});

test("calendar permission is opt-in and recurring instances are linked and reminded independently", async()=>{
  using fixture = new LibraryFixture();
  const {store, id} = fixture;
  let reads = 0, notices = 0;
  const item = {event:"1",series:"weekly",start:Date.now()+40_000,end:Date.now()+900_000,
    participants:"佐藤",title:"朝会",url:"https://example.com/meeting"};
  const next = {...item,start:item.start+86400000,end:item.end+86400000};
  const calendar = new Calendar(store,async()=>{reads++;return {entries:[item,next],missing:[]};},()=>{notices++;},()=>true);
  const api = calendar.requests(key=>store.requireMeeting(key));
  expect((await api.upcoming({})).events).toHaveLength(0);
  expect(reads).toBe(0);
  store.preferences.save({...store.preferences.read(),calendar:true,reminders:true});
  await Promise.all([calendar.remind(),calendar.remind()]);
  expect([reads,notices]).toEqual([1,1]);
  const created = await api.eventMeeting(item);
  expect(await api.eventMeeting(item)).toBe(created);
  expect(store.library.metadata(created).participants).toBe("佐藤");
  await expect(api.eventMeeting({...item,id})).rejects.toThrow();
  await api.eventMeeting({...next,id});
  expect(store.library.search({series:"weekly"}).items).toHaveLength(2);
  await api.unlinkEvent({id});
  expect(store.library.metadata(id).event).toBeUndefined();
});

test("pausing while an agenda loads does not consume the reminder",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const item={event:"event",series:"",title:"予定",participants:"",url:"",start:Date.now()+30_000,end:Date.now()+600_000};
  const pending=Promise.withResolvers<CalendarEntry[]>();
  const notices:string[]=[];
  const calendar=new Calendar(store,async()=>({entries:await pending.promise,missing:[]}),notice=>notices.push(notice.title),()=>true);
  store.preferences.save({...store.preferences.read(),calendar:true,reminders:true});
  const check=calendar.remind();
  store.preferences.save({...store.preferences.read(),meetingDetection:false});
  pending.resolve([item]);
  await check;
  expect(notices).toEqual([]);
  store.preferences.save({...store.preferences.read(),meetingDetection:true});
  await calendar.remind();
  expect(notices).toEqual([item.title]);
});

test("changing calendars cancels reservations and ignores the previous pending fetch",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const item={event:"old",series:"",title:"予定",participants:"",url:"",start:Date.now()+60_000,end:Date.now()+600_000};
  const pending=Promise.withResolvers<typeof item[]>();
  const calendar=new Calendar(store,async()=>({entries:await pending.promise,missing:[]}),()=>{},()=>true);
  store.preferences.save({...store.preferences.read(),calendar:true});
  store.library.reserve(item,true);
  const stale=calendar.requests(()=>{}).upcoming({});
  store.preferences.save({...store.preferences.read(),calendarSource:"google"});
  calendar.reset();
  pending.resolve([item]);
  expect(await stale).toEqual({events:[],missing:[]});
  expect(store.library.reservations()).toEqual([]);
});

test("auto-record is occurrence-specific, reconfirms availability and never catches up after sleep", async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const start = Date.now()+120_000;
  const item = {event:"once",series:"weekly",start,end:start+900_000,participants:"",title:"朝会",url:""};
  const next = {...item,start:start+180_000};
  const started:number[] = [];
  let items = [item,next];
  const calendar = new Calendar(store,async()=>({entries:items,missing:[]}),()=>{},()=>true,entry=>started.push(entry.start));
  const api = calendar.requests(()=>{});
  store.preferences.save({...store.preferences.read(),calendar:true});
  try {
    await api.autoRecord({...item,enabled:true});
    expect((await api.upcoming({})).events.map(entry=>entry.autoRecord)).toEqual([true,false]);
    await api.autoRecord({...next,enabled:true});
    setSystemTime(start);
    await Promise.all([calendar.remind(),calendar.remind()]);
    expect(started).toEqual([start]);
    setSystemTime(next.start+61_000);
    await calendar.remind();
    expect(started).toEqual([start]);
    expect(store.library.reservations()).toEqual([]);
    setSystemTime(start);
    await api.autoRecord({...next,enabled:true});
    items = [];
    setSystemTime(next.start);
    await calendar.remind();
    expect(started).toEqual([start]);
    store.library.reserve(next,true);
    store.preferences.save({...store.preferences.read(),calendar:false});
    expect(store.library.reservations()).toEqual([]);
  } finally { setSystemTime(); }
});

test("agenda gaps merge overlaps, respect hidden busy events and require complete coverage",async()=>{
  using fixture=new LibraryFixture();
  const {store}=fixture;
  store.preferences.save({...store.preferences.read(),calendar:true,includeUnconfirmed:false});
  const day=new Date();
  day.setDate(day.getDate()+1);
  const at=(hour:number)=>day.setHours(hour,0,0,0);
  const slot=(start:number,end:number):CalendarEntry=>({event:String(start),start:at(start),end:at(end),
    title:"test",series:"",participants:"",url:"",response:"accepted"});
  const entries=[slot(9,11),slot(10,11),{...slot(11,12),response:"tentative" as const},
    {...slot(12,13),free:true},{...slot(13,14),response:"declined" as const},slot(14,15),slot(15,17),slot(18,19)];
  let incomplete=false;
  const calendar=new Calendar(store,async()=>({entries,missing:incomplete?["mac"]:[]}),()=>{},()=>false);
  const api=calendar.requests(()=>{});
  const result=await api.upcoming({});
  expect(result.events.some(item=>item.start===at(11))).toBe(false);
  expect(result.gaps).toEqual([{start:at(12),end:at(14)},{start:at(17),end:at(18)}]);
  entries.splice(0,entries.length,slot(9,10),{...slot(11,12),response:"tentative"});
  const filtered=await api.upcoming({refresh:true});
  expect(filtered.events).toHaveLength(1);
  expect(filtered.gaps).toEqual([{start:at(10),end:at(11)}]);
  incomplete=true;
  expect((await api.upcoming({refresh:true})).gaps).toBeUndefined();
});
