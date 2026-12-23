import { afterEach, expect, setSystemTime, test } from "bun:test";
import type { CalendarEntry } from "../src/contract/calendar";
import type { MeetingNotice, MeetingNoticeAction } from "../src/contract/meeting-notification";
import type { Preferences } from "../src/contract/preferences";
import type { RecordingSetup } from "../src/contract/recording-preferences";
import { Calendar } from "../src/main/calendar";
import { meetingNoticeActions } from "../src/main/meeting-notice-actions";
import { MeetingNotices } from "../src/main/meeting-notices";
import { shellLanguage } from "../src/main/shell-language";
import { LibraryFixture } from "./fixtures/library";

afterEach(()=>setSystemTime());

const call = {kind:"call",key:"call"} as const;
const tick = () => Bun.sleep(0);

function scenario() {
  const fixture = new LibraryFixture();
  const {store} = fixture;
  const save = (patch:Partial<Preferences>)=>store.preferences.save({...store.preferences.read(),...patch});
  save({calendar:true,calendarSource:"both",reminders:true,notifyCall:true,notificationPresentation:"prominentPopup"});
  const start = Date.now()+30_000;
  const event:CalendarEntry = {event:"private-id",provider:"mac",series:"",title:"Quarterly review",start,end:start+900_000,
    participants:"private guest",description:"private agenda",location:"private address",url:"https://meet.google.com/private-link"};
  const state = {entries:[event],busy:false,fail:false,refresh:async()=>state.entries};
  const frames:{notice:MeetingNotice;signal:AbortSignal;choose:(action:MeetingNoticeAction)=>void}[] = [];
  const opened:string[] = [], started:string[] = [], system:string[] = [], reads:string[] = [];
  const shown:{id?:string;setup?:RecordingSetup}[] = [];
  const notices = new MeetingNotices({settings:()=>store.preferences.read(),busy:()=>state.busy,shell:shellLanguage("en"),
    system:body=>system.push(body),present:async (notice,signal)=>{
      if (state.fail) throw new Error("unavailable");
      return new Promise<MeetingNoticeAction>(resolve=>{
        frames.push({notice,signal,choose:resolve});
        signal.addEventListener("abort",()=>resolve("record"),{once:true});
      });
    },
    perform:meetingNoticeActions({store,changed:()=>{},show:(id,setup)=>shown.push({id,setup}),
      open:async url=>{opened.push(url);return true;},
      recorder:{ready:()=>{if (state.busy) throw new Error("busy");},follow:()=>async()=>{},
        start:(id,launch)=>{started.push(id);void launch.open();}},
      meetings:{record:(id,launch)=>{store.beginRecording(id,undefined,"both",launch?.occurrence);started.push(id);}},
    }),
  });
  const calendar = new Calendar(store,async (_,signal,provider)=>{
    reads.push(provider ?? "all");
    return {entries:signal ? await state.refresh() : state.entries,missing:[]};
  },reminder=>notices.enqueue(reminder),()=>true);
  return {notices,calendar,state,store,save,frames,opened,started,system,reads,shown,event,
    [Symbol.dispose]() { notices.shutdown(); fixture[Symbol.dispose](); }};
}

test("system notices and a failed popup never include meeting content",async()=>{
  using app = scenario();
  app.save({notificationPresentation:"systemNotification"});
  await app.calendar.remind();
  app.notices.enqueue(call);
  app.save({notificationPresentation:"prominentPopup"});
  app.state.fail = true;
  app.calendar.reset();
  await app.calendar.remind();
  await tick();
  expect(app.frames).toHaveLength(0);
  expect(app.system).toEqual(["Your meeting starts soon.","Call detected. Start recording from the menu bar.","Your meeting starts soon."]);
});

test("pausing notifications clears both the visible call and queued event without changing either source",async()=>{
  using app = scenario();
  app.notices.enqueue(call);
  await app.calendar.remind();
  app.save({meetingDetection:false});
  app.notices.sync();
  expect(app.frames[0].signal.aborted).toBe(true);
  app.save({meetingDetection:true});
  await tick();
  expect(app.frames).toHaveLength(1);
  expect(app.shown).toEqual([]);
  app.notices.enqueue(call);
  expect(app.frames).toHaveLength(2);
  expect(app.store.preferences.read()).toMatchObject({notifyCall:true,reminders:true});
});

test("paused alerts neither poll for reminders nor send system notifications and resume with the chosen sources",async()=>{
  using app = scenario();
  app.save({meetingDetection:false,notificationPresentation:"systemNotification"});
  app.notices.enqueue(call);
  await app.calendar.remind();
  expect(app.reads).toEqual([]);
  expect(app.system).toEqual([]);
  app.save({meetingDetection:true,notifyCall:false});
  app.notices.enqueue(call);
  await app.calendar.remind();
  expect(app.system).toEqual(["Your meeting starts soon."]);
});

test("only the foreground ticket can act, and a cancelled call cannot start recording", async()=>{
  using app = scenario();
  const {notices,calendar,state,frames,shown} = app;
  notices.enqueue(call);
  notices.enqueue(call);
  state.entries.push({...app.event,event:"second",title:"Next event"});
  await calendar.remind();
  expect(frames).toHaveLength(1);
  notices.clearCall();
  await tick();
  expect(frames[0].signal.aborted).toBe(true);
  expect(shown).toHaveLength(0);
  expect(frames[1].notice.title).toBe(app.event.title);
  frames[1].choose("dismiss");
  await tick();
  expect(frames[2].notice.title).toBe("Next event");
  calendar.reset();
  notices.sync();
  expect(frames[2].signal.aborted).toBe(true);
  await tick();
  expect(app.opened).toHaveLength(0);
  expect(app.system).toHaveLength(0);
});

test("a call starts through the main window with the displayed source and screen settings",async()=>{
  using app = scenario();
  app.save({source:"mic",screenshotWindow:true,screenshotInterval:30});
  app.notices.enqueue(call);
  const {notice,choose} = app.frames[0];
  expect(notice.precaution).toBe("Microphone only · Capture the entire main display");
  choose("record");
  choose("record");
  await tick();
  expect(app.shown).toHaveLength(1);
  expect(app.shown[0].setup).toMatchObject({source:"mic",captureDisplay:true});
  expect(app.shown[0].id).toBeUndefined();
});

test("a conference displays only its host, then joins the refreshed URL once via the existing recorder",async()=>{
  using app = scenario();
  app.save({screenshotWindow:true,screenshotInterval:30,liveCanvas:true,imageProvider:"fixture",imageModel:"vision"});
  await app.calendar.remind();
  const {notice,choose} = app.frames[0];
  expect(JSON.stringify(notice)).not.toContain("private");
  expect(notice.detail).toContain("meet.google.com");
  expect(notice.precaution).toContain("Capture only the meeting window · Share with Live Canvas");
  const next = {...app.event,url:"https://meet.google.com/refreshed"};
  app.state.entries = [next];
  choose("joinAndRecord");
  choose("join");
  await tick();
  expect(app.reads).toEqual(["all","mac"]);
  expect(app.started).toHaveLength(1);
  expect(app.shown[0].id).toBe(app.started[0]);
  expect(app.opened).toEqual([next.url]);
});

test("an active recording only offers joining, never a second recording", async()=>{
  using app = scenario();
  app.state.busy = true;
  await app.calendar.remind();
  const {notice,choose} = app.frames[0];
  expect(notice.actions.map(item=>item.action)).toEqual(["join","dismiss"]);
  expect(notice.precaution).toBe("");
  choose("join");
  await tick();
  expect(app.opened).toEqual([app.event.url]);
  expect(app.started).toHaveLength(0);
  expect(app.shown).toHaveLength(0);
});

test("offline recording links the fresh event and consumes the reservation in the recording transaction",async()=>{
  using app = scenario();
  const offline = {...app.event,url:""};
  app.state.entries = [offline];
  app.store.library.reserve(offline,true);
  await app.calendar.remind();
  app.frames[0].choose("record");
  await tick();
  expect(app.store.library.reservations()).toEqual([]);
  expect(app.started).toEqual([app.store.library.link(offline)]);
  expect(app.opened).toHaveLength(0);
});

for (const change of ["removed","host","provider","filter","reset","recording","setup","style","pause","reminders","expired","quit"]) {
  test(`an action waiting for calendar refresh cannot start after a change: ${change}`, async()=>{
    using app = scenario();
    const {state,calendar,notices,save,frames,event} = app;
    const loading = Promise.withResolvers<CalendarEntry[]>();
    state.refresh = ()=>loading.promise;
    await calendar.remind();
    frames[0].choose("joinAndRecord");
    await tick();
    expect(app.reads).toEqual(["all","mac"]);
    if (change === "removed") state.entries=[];
    if (change === "host") state.entries=[{...event,url:"https://zoom.us/other"}];
    if (change === "provider") state.entries=[{...event,provider:"google"}];
    if (change === "filter") save({includeSolo:false});
    if (change === "reset") calendar.reset();
    if (change === "recording") state.busy=true;
    if (change === "setup") save({source:"mic"});
    if (change === "style") save({notificationPresentation:"systemNotification"});
    if (change === "pause") save({meetingDetection:false});
    if (change === "reminders") save({reminders:false});
    if (change === "expired") setSystemTime(event.start+61_000);
    if (change === "quit") notices.shutdown();
    notices.sync();
    loading.resolve(state.entries);
    await tick();
    expect(app.opened).toEqual([]);
    expect(app.started).toEqual([]);
    expect(app.shown).toEqual([]);
  });
}
