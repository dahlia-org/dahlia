import { expect, test } from "bun:test";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import { microphoneTests } from "../src/main/microphone-tests";
import { Meetings } from "../src/main/meetings";
import { MeetingErrors } from "../src/main/meeting-errors";
import { Media } from "../src/platform/media";
import { microphoneEvent, testMicrophone } from "../src/platform/microphone-test";
import { LibraryFixture } from "./fixtures/library";
import { temporaryDirectories, waitFor } from "./fixtures/meetings";

const temporaryDirectory=temporaryDirectories();
const options=()=>({id:crypto.randomUUID(),locale:"ja-JP",microphone:""});

test("only valid input measurements, formats and limited previews leave the adapter",()=>{
  const input={buffers:3,levels:[0,53,100],sampleRate:48000,latencyMs:27};
  expect(microphoneEvent(JSON.stringify({...input,extra:"ignored"}))).toEqual({input});
  expect(microphoneEvent('{"recognitionRate":16000,"recognitionChannels":1}')).toEqual({recognitionFormat:{sampleRate:16000,channels:1}});
  expect(microphoneEvent(JSON.stringify({text:"x".repeat(5000)})).text?.length).toBe(4096);
  for (const invalid of [{levels:[]},{levels:[-1]},{levels:[101]},{levels:[null]},{sampleRate:0},{buffers:0},{latencyMs:-2}]) {
    expect(()=>microphoneEvent(JSON.stringify({...input,...invalid}))).toThrow();
  }
  expect(()=>microphoneEvent('{"failure":"not a valid error"}')).toThrow();
});

test("a stale view cannot inspect or interrupt another microphone test; shutdown waits for exit",async()=>{
  const helper=join(temporaryDirectory(),"input");
  writeFileSync(helper,`#!/bin/sh
test "$1" = test-microphone || exit 1
printf '{"device":"fixture"}\\n{"text":"あ'
printf 'いう"}\\n'
cat >/dev/null
echo '{"text":"late"}'
`,{mode:0o700});
  const sessions=microphoneTests((input,signal,publish)=>testMicrophone(helper,input,signal,publish),()=>false);
  const {startMicrophoneTest:start,microphoneTestStatus:read,stopMicrophoneTest:stop}=sessions.requests;
  const first=options(),second=options();
  for (const invalid of [{id:""},{locale:"../../"},{microphone:"ab\0cd"},{microphone:"a".repeat(1025)}]) {
    expect(()=>start({...first,...invalid})).toThrow();
  }
  await start(first);
  expect(()=>start(second)).toThrow();
  await stop(first);
  await start(second);
  try {
    expect(await read(first)).toBeNull();
    await stop(first);
    expect(sessions.busy).toBe(true);
    for (let index=0;index<100 && !(await read(second))?.text;index++) await Bun.sleep(10);
    expect(await read(second)).toMatchObject({device:"fixture",text:"あいう"});
  } finally { await sessions.shutdown(); }
  expect(await read(second)).toBeNull();
  expect(sessions.busy).toBe(false);
  expect(()=>start(options())).toThrow();
});

test("a failed test exposes only actionable state and returns no retained text",async()=>{
  for (const failure of ["permission","input"] as const) {
    const sessions=microphoneTests(async(_input,_signal,publish)=>{
      if (failure==="permission") publish({failure});
      else throw new Error("private native details");
    },()=>false);
    const session=options();
    await sessions.requests.startMicrophoneTest(session);
    await waitFor(()=>sessions.busy,false);
    expect(await sessions.requests.microphoneTestStatus(session)).toEqual({failure,remaining:0});
    expect(await sessions.requests.microphoneTestStatus(session)).toBeNull();
  }
});

test("an abandoned view releases the microphone without a stop request",async()=>{
  const sessions=microphoneTests((_input,signal)=>new Promise(resolve=>signal.addEventListener("abort",()=>resolve())),()=>false);
  const session=options();
  await sessions.requests.startMicrophoneTest(session);
  expect(sessions.busy).toBe(true);
  await Bun.sleep(3150);
  expect(sessions.busy).toBe(false);
  expect(await sessions.requests.microphoneTestStatus(session)).toBeNull();
});

test("recording claims the device only after test shutdown, and rejects competing tests",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const media=new Media("unused");
  const closed=Promise.withResolvers<void>();
  const steps:string[]=[];
  let app:Meetings;
  const sessions=microphoneTests(async(_input,signal,publish)=>{
    publish({text:"not saved"});
    signal.addEventListener("abort",()=>steps.push("stop test"));
    await closed.promise;
    steps.push("released");
  },()=>!!app.active);
  store.preferences.save({...store.preferences.read(),source:"mic",autoTranscribe:false,liveDraft:false});
  media.record=async(directory,_settings,events)=>{
    steps.push("record");
    events.ready(()=>{});
    writeFileSync(join(directory,"mic.caf"),"fixture");
    writeFileSync(join(directory,"mic.start"),"0");
  };
  app=new Meetings(store,media,()=>{},{errors:new MeetingErrors(()=>{}),stopMicrophoneTest:sessions.stop});
  const session=options();
  await sessions.requests.startMicrophoneTest(session);
  expect(store.details(id).recordings).toHaveLength(0);
  app.record(id);
  expect(steps).toEqual(["stop test"]);
  expect(await sessions.requests.microphoneTestStatus(session)).toBeNull();
  expect(()=>sessions.requests.startMicrophoneTest(options())).toThrow("録音");
  closed.resolve();
  await waitFor(()=>app.active,undefined);
  expect(steps).toEqual(["stop test","released","record"]);
  expect(store.details(id).recordings).toHaveLength(1);
});
