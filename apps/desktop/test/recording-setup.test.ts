import { expect, test } from "bun:test";
import { recordingChoices } from "../src/contract/recording-preferences";
import { Meetings } from "../src/main/meetings";
import { recordingRequests, recordingSetupRequests } from "../src/main/recording-requests";
import { Media } from "../src/platform/media";
import { LibraryFixture } from "./fixtures/library";

const microphones = {microphones: () => [], setInputVolume() {}, openSoundInput() {}};

function setup({store}:LibraryFixture) {
  const meetings=new Meetings(store,new Media("unused"),()=>{});
  const notifications:string[]=[];
  const panel=recordingSetupRequests(meetings,store.preferences,microphones,()=>notifications.push("preferences"));
  return {meetings,panel,notifications,main:recordingRequests(meetings,store)};
}

test("the recording panel edits only its four fields, preserving other changes and offline microphones",async()=>{
  using fixture=new LibraryFixture();
  const {panel,notifications}=setup(fixture);
  const preferences=fixture.store.preferences;
  const expected=await panel.recordingSetup({});
  expect(expected).toEqual({source:"both",microphone:"",live:false,subtitleLocale:"ja-JP",locale:"ja-JP",captureDisplay:false,liveCanvas:false,analyzeCaptures:false,
    captionLocales:["auto","ja-JP","en-US"]});
  const updated={...preferences.read(),language:"English",retentionDays:7};
  preferences.save(updated);
  const choices={...recordingChoices(expected),source:"mic" as const,microphone:"offline",subtitleLocale:"en-US"};
  const extra={...choices,retentionDays:0,liveCanvas:true,profile:"ignored",screenshotInterval:20};
  const saved=await panel.configureRecording({expected,choices:extra});
  expect(saved).toEqual({...expected,...choices});
  expect(await panel.microphones({})).toEqual([]);
  await panel.configureRecording({expected:saved,choices:{...choices,live:true}});
  expect(notifications).toEqual(["preferences","preferences"]);
  expect(fixture.reopen().preferences.read()).toEqual({...updated,...choices,live:true});
});

test("Canvas defaults require explicit confirmation of the current vision destination",async()=>{
  using fixture=new LibraryFixture();
  const {panel}=setup(fixture);
  const preferences=fixture.store.preferences;
  const expected=await panel.recordingSetup({});
  const choices=recordingChoices(expected);
  const canvas={enabled:true as const,confirmed:{provider:"test",model:"vision"}};
  expect(()=>panel.configureRecording({expected,choices,canvas})).toThrow();
  preferences.save({...preferences.read(),imageProvider:"test",imageModel:"other"},"account");
  expect(()=>panel.configureRecording({expected,choices,canvas})).toThrow();
  expect(preferences.read().liveCanvas).toBeFalse();
  const current=await panel.recordingSetup({});
  const saved=await panel.configureRecording({expected:current,choices,canvas:{enabled:true,confirmed:current.canvasDestination!}});
  expect(saved.liveCanvas).toBeTrue();
  await panel.configureRecording({expected:saved,choices,canvas:{enabled:false}});
  expect(fixture.reopen().preferences.read().liveCanvas).toBeFalse();
});

test("an outdated panel cannot overwrite recording settings or start recording a draft",async()=>{
  using fixture=new LibraryFixture();
  const {meetings,panel,main,notifications}=setup(fixture);
  const {preferences}=fixture.store;
  const id=meetings.newDraft().meeting!.id;
  for (const patch of [{source:"system" as const},{screenshotInterval:20},{liveCanvas:true,imageProvider:"test",imageModel:"test"},
    {analyzeCaptures:true},{locale:"ko-KR"},{microphone:"other"}]) {
    const expected=await panel.recordingSetup({});
    const current={...preferences.read(),...patch};
    preferences.save(current,"account");
    expect(()=>panel.configureRecording({expected,choices:recordingChoices(expected)})).toThrow("録音設定が変わりました");
    expect(()=>main.record({id,expected})).toThrow("録音設定が変わりました");
    expect(preferences.read()).toEqual(current);
  }
  expect(notifications).toEqual([]);
  expect(meetings.active).toBeUndefined();
  expect(fixture.store.library.search({}).items).toHaveLength(2);
});

test("a panel opened before narrowing the language scope cannot restore an excluded language",async()=>{
  using fixture=new LibraryFixture();
  const {panel,notifications}=setup(fixture);
  const {preferences}=fixture.store;
  const expected=await panel.recordingSetup({});
  const current=preferences.read();
  preferences.save({...current,recognition:{...current.recognition,selected:["ja-JP"]}});
  const choices={...recordingChoices(expected),subtitleLocale:"en-US"};
  expect(()=>panel.configureRecording({expected,choices})).toThrow("字幕");
  expect(notifications).toEqual([]);
  expect(await panel.recordingSetup({})).toEqual({...expected,captionLocales:["auto","ja-JP"]});
});

test("invalid recording choices and in-progress edits leave settings unchanged",async()=>{
  using fixture=new LibraryFixture();
  const {panel,notifications}=setup(fixture);
  const expected=await panel.recordingSetup({});
  const choices=recordingChoices(expected);
  for (const patch of [{subtitleLocale:"bad"},{microphone:"\0"},{microphone:"x".repeat(1025)}]) {
    expect(()=>panel.configureRecording({expected,choices:{...choices,...patch}})).toThrow();
  }
  const busy=recordingSetupRequests({requireRecordable(){throw new Error("busy");}},fixture.store.preferences,microphones,()=>notifications.push("saved"));
  expect(()=>busy.configureRecording({expected,choices:{...choices,live:false}})).toThrow("busy");
  expect(await panel.recordingSetup({})).toEqual(expected);
  expect(notifications).toEqual([]);
});
