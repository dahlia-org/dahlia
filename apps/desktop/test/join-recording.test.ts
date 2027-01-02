import {expect, test} from "bun:test";
import {canJoinAndRecord, type CalendarLoad} from "../src/contract/calendar";
import type {CaptureTarget, WindowTarget} from "../src/contract/media";
import {joinPlan} from "../src/contract/recording-preferences";
import {Calendar} from "../src/main/calendar";
import {MeetingErrors} from "../src/main/meeting-errors";
import {Meetings} from "../src/main/meetings";
import {recordingControls} from "../src/main/recording-requests";
import {Media} from "../src/platform/media";
import type {MeetingWindowSearch} from "../src/platform/meeting-links";
import {LibraryFixture} from "./fixtures/library";
import {waitFor} from "./fixtures/meetings";

const lobby = {id:41,pid:26};
const meeting = {id:42,pid:26};

function setup({store}: LibraryFixture, start?: Promise<void>) {
  const media = new Media("unused");
  const targets: {target:CaptureTarget; signal:AbortSignal; send:Parameters<Media["watch"]>[3]}[] = [];
  media.record = async (cwd,_settings,{ready})=>{
    await Bun.write(cwd+"/speech.ndjson",'{"count":0}\n');
    if (start) await start;
    await new Promise<void>(resolve=>ready(resolve));
  };
  media.watch = async (_settings,target,signal,send)=>{
    targets.push({target,signal,send});
    await new Promise<void>(resolve=>signal.addEventListener("abort",()=>resolve(),{once:true}));
  };
  const errors = new MeetingErrors(()=>{});
  const app = new Meetings(store,media,()=>{},{errors});
  const panel = recordingControls(app);
  const event = {event:"weekly",series:"series",start:Date.now()+50_000,end:Date.now()+100_000,title:"Test",
    participants:"",url:"https://meet.google.com/fixture"};
  const slot = {event:event.event,start:event.start,host:"meet.google.com",plan:joinPlan(store.preferences.read())};
  const launches:string[][] = [];
  const finish = Promise.withResolvers<void>();
  const search = {signal:undefined as AbortSignal|undefined,select:(_target: WindowTarget|null)=>{}};
  const follow = (url:string, applications:string[]): MeetingWindowSearch => async (signal,select)=>{
    launches.push(["follow",url,...applications]);
    Object.assign(search,{signal,select});
    await finish.promise;
  };
  store.preferences.save({...store.preferences.read(),calendar:true,autoTranscribe:false,meetingLinkDefault:"application:browser"});
  const source = {read:async (): Promise<CalendarLoad>=>({entries:[{...event},{...event,event:"day",allDay:true}],missing:[]})};
  const calendar = new Calendar(store,()=>source.read(),()=>{},
    (url,apps)=>!!launches.push(["open",url,...apps]));
  const api = calendar.requests(id=>app.materializeMeeting(id),undefined,{ready:()=>app.requireRecordable(),start:(id,launch)=>app.record(id,launch),follow});
  return {app,api,panel,errors,targets,slot,event,launches,search,finish,source,calendar};
}

test("every entry point refreshes the occurrence, including a changed path on the same host",async()=>{
  using fixture = new LibraryFixture();
  const {id,store} = fixture;
  const {app,api,slot,event,launches,search,finish} = setup(fixture);
  await api.eventMeeting({...slot,id});
  const original = event.url;
  event.url += "-changed";
  await api.upcoming({refresh:true});
  await api.openEvent({id});
  await api.joinEvent(slot);
  const latest = event.url + "-again";
  event.url = latest;
  await api.openEvent({id,target:slot});
  store.preferences.save({...store.preferences.read(),screenshotWindow:true});
  expect(await api.joinAndRecord({...slot,id,plan:joinPlan(store.preferences.read())})).toBe(id);
  expect(launches).toEqual([["open",original+"-changed","browser"],["open",original+"-changed","browser"],
    ["open",latest,"browser"],["follow",latest,"browser"]]);
  expect(store.library.metadata(id).event?.url).toBe(original);
  search.select(null);
  finish.resolve();
  await app.shutdown();
});

test("a linked all-day event can be joined but cannot start a recording",async()=>{
  using fixture = new LibraryFixture();
  const {id,store} = fixture;
  const {app,api,slot,event,launches} = setup(fixture);
  store.preferences.save({...store.preferences.read(),includeAllDay:true});
  const day = {...slot,event:"day"};
  const agenda = await api.upcoming({});
  expect(agenda.events.map(item=>canJoinAndRecord(item))).toEqual([true,false]);
  expect(canJoinAndRecord({allDay:false})).toBe(false);
  expect(canJoinAndRecord(undefined)).toBe(false);
  await api.eventMeeting({...day,id});
  await expect(api.joinAndRecord(day)).rejects.toThrow();
  await expect(api.joinAndRecord({...day,id})).rejects.toThrow();
  expect(app.active).toBeUndefined();
  await api.openEvent({id,target:day});
  expect(launches).toEqual([["open",event.url,"browser"]]);
  await app.shutdown();
});

test("failed, deleted, expired or changed calendar targets never fall back to a saved URL",async()=>{
  using fixture = new LibraryFixture();
  const {id,store} = fixture;
  const {app,api,slot,event,source,launches} = setup(fixture);
  await api.eventMeeting({...slot,id});
  await api.autoRecord({...slot,enabled:true});
  const read = source.read;
  async function rejectAll() {
    await expect(api.joinEvent(slot)).rejects.toThrow();
    await expect(api.openEvent({id})).rejects.toThrow();
    await expect(api.joinAndRecord({...slot,id})).rejects.toThrow();
    await expect(api.joinAndRecord(slot)).rejects.toThrow();
  }
  source.read = async()=>{throw new Error("offline");};
  await rejectAll();
  source.read = async()=>({entries:[],missing:["mac"]});
  await rejectAll();
  source.read = async()=>({entries:[{...event,end:Date.now()-1}],missing:[]});
  await rejectAll();
  source.read = read;
  event.url = "https://example.org/replaced";
  await rejectAll();
  expect(store.library.reservations()).toHaveLength(1);
  store.preferences.save({...store.preferences.read(),calendar:false});
  event.url = "https://meet.google.com/fixture";
  await rejectAll();
  expect(launches).toEqual([]);
  expect(app.active).toBeUndefined();
  expect(store.library.reservations()).toHaveLength(0);
  await app.shutdown();
});

test("a join waits for an earlier refresh and rechecks linkage, scope and trash after reading",async()=>{
  using fixture = new LibraryFixture();
  const {id,store} = fixture;
  const {app,api,slot,event,source,calendar,launches} = setup(fixture);
  await api.eventMeeting({...slot,id});
  const earlier = Promise.withResolvers<CalendarLoad>();
  const read = source.read;
  source.read = () => earlier.promise;
  const agenda = api.upcoming({refresh:true});
  const joining = api.joinEvent(slot);
  source.read = read;
  earlier.resolve({entries:[{...event,url:"https://meet.google.com/outdated"}],missing:[]});
  await Promise.all([agenda,joining]);
  expect(launches).toEqual([["open",event.url,"browser"]]);
  for (const change of [()=>calendar.reset(),()=>store.preferences.save({...store.preferences.read(),calendarSource:"both"}),
    ()=>store.library.organize({id,trashed:true}),()=>store.library.unlink(id)]) {
    const pending = Promise.withResolvers<CalendarLoad>();
    source.read = () => pending.promise;
    const action = api.joinAndRecord({...slot,id});
    change();
    pending.resolve(await read());
    await expect(action).rejects.toThrow();
    store.library.organize({id,trashed:false});
  }
  expect(launches).toHaveLength(1);
  expect(app.active).toBeUndefined();
  await app.shutdown();
});

test("joining alone leaves reservations and audio untouched; recording reuses the linked occurrence and respects opt-in", async()=>{
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const {app,api,slot,event,launches,targets} = setup(fixture);
  await api.autoRecord({...slot,enabled:true});
  await api.joinEvent(slot);
  expect(launches).toEqual([["open",event.url,"browser"]]);
  expect(app.active).toBeUndefined();
  expect(store.library.reservations()).toHaveLength(1);
  expect(await api.eventMeeting({...slot,id})).toBe(id);
  await expect(api.joinAndRecord({...slot,id,start:slot.start+1})).rejects.toThrow();
  await expect(api.joinAndRecord({...slot,host:"wrong"})).rejects.toThrow();
  await expect(api.joinAndRecord({...slot,event:"day"})).rejects.toThrow();
  expect(await api.joinAndRecord({...slot,id})).toBe(id);
  expect(store.library.reservations()).toHaveLength(0);
  expect(app.active?.meeting).toBe(id);
  await expect(api.joinAndRecord(slot)).rejects.toThrow();
  expect(launches).toEqual(Array(2).fill(["open",event.url,"browser"]));
  expect(targets).toHaveLength(0);
  await app.shutdown();
});

test("a changed sharing scope needs a fresh preview before opening, creating or consuming a reservation",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const {app,api,slot,launches} = setup(fixture);
  await api.autoRecord({...slot,enabled:true});
  for (const changes of [{screenshotInterval:30}, {screenshotInterval:0,liveCanvas:true,imageProvider:"fixture",imageModel:"vision"}]) {
    store.preferences.save({...store.preferences.read(),...changes});
    await expect(api.joinAndRecord(slot)).rejects.toThrow("設定が変わりました");
  }
  expect(store.library.reservations()).toHaveLength(1);
  expect(store.library.search({query:"Test"}).items).toHaveLength(0);
  expect(launches).toEqual([]);
  expect(app.active).toBeUndefined();
  await app.shutdown();
});

test("selection waits for audio, replaces a closed lobby, and cannot override a manual choice or a later recording",async()=>{
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const ready = Promise.withResolvers<void>();
  const {app,api,panel,slot,event,search,targets,launches,finish} = setup(fixture,ready.promise);
  store.preferences.save({...store.preferences.read(),screenshotWindow:true,screenshotInterval:30});
  const id = await api.joinAndRecord({...slot,plan:joinPlan(store.preferences.read())});
  expect(launches).toEqual([["follow",event.url,"browser"]]);
  const job = app.active!;
  const {recording} = job;
  const capture = job.automatic!.id;
  expect(job.automatic?.target).toBe("selecting");
  expect(JSON.stringify(job)).not.toContain(event.url);
  search.select(null);
  search.select(lobby);
  expect(targets).toHaveLength(0);
  ready.resolve();
  await waitFor(()=>job.automatic?.target,"window");
  search.select(null);
  expect(targets[0].signal.aborted).toBe(true);
  expect(job.automatic?.target).toBe("selecting");
  search.select(meeting);
  expect(targets.map(item=>item.target)).toEqual([lobby,meeting]);
  targets[0].send({created:Date.now(),image:Uint8Array.of(1)});
  expect(store.details(id).shots).toHaveLength(0);
  await panel.stopAutomatic({recording,capture});
  expect(search.signal?.aborted).toBe(true);
  expect(targets[1].signal.aborted).toBe(true);
  app.startAutomatic(recording,lobby);
  search.select(meeting);
  finish.reject(new Error("Late failure"));
  await panel.stopAutomatic({recording,capture});
  expect(job.automatic?.target).toBe("window");
  expect(targets).toHaveLength(3);
  app.stop(recording);
  await waitFor(()=>app.active,undefined);
  app.record(id);
  await waitFor(()=>app.active?.automatic?.target,"display");
  search.select(meeting);
  expect(targets.at(-1)?.target).toBe("display");
  expect(app.detail(id).errors).toEqual([]);
  await app.shutdown();
});

for (const outcome of ["missing","failure","cancel","stop"] as const) {
  test(`window search ${outcome} never silently switches to the main display`,async()=>{
    using fixture = new LibraryFixture();
    const {store} = fixture;
    const {app,api,errors,panel,slot,search,targets,finish} = setup(fixture);
    store.preferences.save({...store.preferences.read(),screenshotWindow:true,screenshotInterval:10});
    await api.joinAndRecord({...slot,plan:joinPlan(store.preferences.read())});
    const job = app.active!;
    const {recording} = job;
    if (outcome==="failure") finish.reject(new Error("launch"));
    else {
      search.select(null);
      if (outcome==="cancel") await panel.stopAutomatic({recording,capture:job.automatic!.id});
      if (outcome==="stop") app.stop(recording);
      finish.resolve();
    }
    await waitFor(()=>job.automatic,undefined);
    search.select(meeting);
    expect(targets).toEqual([]);
    if (outcome!=="stop") expect(app.active?.phase).toBe("recording");
    if (outcome==="cancel" || outcome==="stop") {
      expect(search.signal?.aborted).toBe(true);
      expect(errors.list(job.meeting)).toEqual([]);
    } else expect(errors.list(job.meeting)[0].message).toContain(outcome==="failure" ? "会議リンク" : "手動");
    await app.shutdown();
  });
}

test("joining from a calendar draft records into that same meeting",async()=>{
  using fixture = new LibraryFixture();
  const {app,api,event,slot}=setup(fixture);
  const id=app.newDraft(undefined,event).meeting!.id;
  try {
    expect(await api.joinAndRecord(slot)).toBe(id);
    expect(app.active?.meeting).toBe(id);
    expect(app.detail(id).metadata?.event?.event).toBe(event.event);
  } finally {await app.shutdown();}
});
