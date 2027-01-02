import { expect, test } from "bun:test";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import type { CaptureEvents } from "../src/platform/audio-capture";
import { Media } from "../src/platform/media";
import { Meetings } from "../src/main/meetings";
import { recordingControls, recordingRequests } from "../src/main/recording-requests";
import { LibraryFixture } from "./fixtures/library";
import { waitFor } from "./fixtures/meetings";

test("levels without captions ignore malformed, unrequested, early, stale and post-stop samples",async()=>{
  using fixture=new LibraryFixture();
  const {store,root,id}=fixture;
  store.preferences.save({...store.preferences.read(),source:"mic",live:false,autoTranscribe:false});
  const helper=join(root,"helper");
  writeFileSync(helper,`#!/bin/sh
set -e
echo '{"source":"mic","level":99}'
echo '{"count":0}' > speech.ndjson
echo ready
echo '{"source":"mic","level":48}'
echo '{"source":"mic","level":-1}'
echo '{"source":"mic","level":101}'
echo '{"source":"mic","level":12.5}'
echo '{"source":"other","level":25}'
echo '{"source":"system","level":77}'
cat >/dev/null
echo '{"source":"mic","level":90}'
printf audio > mic.caf
printf 0 > mic.start
`,{mode:0o700});
  const app=new Meetings(store,new Media(helper),()=>{});
  try {
    const main=recordingRequests(app,store),panel=recordingControls(app);
    await main.record({id});
    const recording=app.active!.recording;
    await waitFor(()=>app.inputLevels(recording).mic,48);
    expect(await main.inputLevels({recording})).toEqual({mic:48});
    expect(await panel.inputLevels({recording})).toEqual({mic:48});
    expect(await panel.inputLevels({recording:"previous"})).toEqual({});
    expect(app.captions(recording)).toEqual({});
    await waitFor(()=>app.inputLevels(recording).mic,undefined);
    await panel.stop({recording});
    await waitFor(()=>app.active,undefined);
    expect(app.inputLevels(recording)).toEqual({});
    expect(app.state(id).errors).toEqual([]);
  } finally { await app.shutdown(); }
});

test("level updates never invalidate the meeting and only resume on acknowledgement",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  store.preferences.save({...store.preferences.read(),source:"both",autoTranscribe:false});
  const media=new Media("unused");
  const done=Promise.withResolvers<void>();
  let capture!:CaptureEvents;
  let changes=0;
  media.record=async(directory,_settings,events)=>{
    capture=events;
    events.ready(done.resolve,{resume:async()=>{}});
    await done.promise;
    writeFileSync(join(directory,"mic.caf"),"audio");
    writeFileSync(join(directory,"mic.start"),"0");
  };
  const app=new Meetings(store,media,()=>{changes++;});
  try {
    app.record(id);
    const job=app.active!;
    const before=changes;
    for (let level=0;level<=100;level++) capture.level("system",level);
    capture.level("mic",0);
    expect(changes).toBe(before);
    expect(app.inputLevels(job.recording)).toEqual({mic:0,system:100});
    capture.trackFailed("system","lost");
    await app.resumeInput(job.recording,job.recovery!.id);
    capture.level("system",82);
    expect(app.inputLevels(job.recording)).toEqual({mic:0});
    capture.resumed("system");
    expect(app.inputLevels(job.recording)).toEqual({mic:0});
    capture.level("system",24);
    expect(app.inputLevels(job.recording)).toEqual({mic:0,system:24});
    app.stop(job.recording);
    capture.level("mic",32);
    expect(app.inputLevels(job.recording)).toEqual({});
    await waitFor(()=>app.active,undefined);
  } finally { await app.shutdown(); }
});
