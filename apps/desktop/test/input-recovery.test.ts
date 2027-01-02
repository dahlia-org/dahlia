import { expect, test } from "bun:test";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import type { AudioInput } from "../src/contract/media";
import { Meetings } from "../src/main/meetings";
import { recordingControls, recordingRequests } from "../src/main/recording-requests";
import { Media } from "../src/platform/media";
import { LibraryFixture } from "./fixtures/library";
import { waitFor } from "./fixtures/meetings";

test.each(["mic","system"] as const)("resume only the failed %s, reject stale actions and retain the gap after reopen",async source=>{
  using fixture=new LibraryFixture();
  const {root,store,id}=fixture;
  const helper=join(root,"helper");
  const other=source==="mic" ? "system" : "mic";
  const code=source==="mic" ? "m" : "s";
  writeFileSync(helper,`#!/bin/sh
set -e
printf original > ${source}.caf
printf 1 > ${source}.start
printf other > ${other}.caf
printf 0 > ${other}.start
echo '{"source":"${source}","warning":"interrupted"}'
echo '{"count":0}' > speech.ndjson
echo ready
echo '{"source":"${source}","lines":[{"text":"discard","partial":true}],"revision":""}'
echo '{"source":"${other}","lines":[{"text":"continuing","partial":true}],"revision":""}'
test "$(dd bs=1 count=1 2>/dev/null)" = ${code}
echo '{"source":"${source}","warning":"not connected"}'
test "$(dd bs=1 count=1 2>/dev/null)" = ${code}
echo '{"source":"${source}","status":"resumed"}'
printf resumed > ${source}-1.caf
printf 8 > ${source}-1.start
echo '{"source":"${source}","lines":[{"text":"resumed","partial":true}],"revision":""}'
cat >/dev/null
`,{mode:0o700});
  store.preferences.save({...store.preferences.read(),live:true,subtitleSource:"both",autoTranscribe:false});
  const app=new Meetings(store,new Media(helper),()=>{});
  const main=recordingRequests(app,store),panel=recordingControls(app);
  await main.record({id});
  const recording=app.active!.recording;
  try {
    await waitFor(()=>app.captions(recording)[other],"continuing");
    expect(app.captions(recording)[source]).toBeUndefined();
    expect(app.active?.source).toBe(other);
    const interruption=app.active!.recovery!.id;
    expect(()=>main.resumeInput({recording:"old",interruption})).toThrow();
    await panel.resumeInput({recording,interruption});
    await waitFor(()=>app.state(id).errors[0]?.message.endsWith("not connected"),true);
    expect(app.active?.source).toBe(other);
    expect(app.active?.recovery?.id).not.toBe(interruption);
    await expect(Promise.resolve(main.resumeInput({recording,interruption}))).rejects.toThrow("状態が変わりました");
    const retry=app.active!.recovery!.id;
    await main.resumeInput({recording,interruption:retry});
    await waitFor(()=>app.captions(recording)[source],"resumed");
    expect(app.active).toMatchObject({source:"both",live:"both",inputGap:true});
    expect(app.active?.recovery).toBeUndefined();
    expect(app.state(id).errors).toEqual([]);
    expect(app.captions(recording)[other]).toBe("continuing");
    await panel.stop({recording});
    await waitFor(()=>app.active,undefined);
  } finally { await app.shutdown(); }
  const saved=fixture.reopen().details(id).recordings[0]!;
  expect(saved).toMatchObject({id:recording,audio:true,interrupted:true});
  expect(saved.audioProblem).toBeUndefined();
  expect(saved.missingTrack).toBeUndefined();
  expect(await Bun.file(join(root,recording,source+".caf")).text()).toBe("original");
  expect(await Bun.file(join(root,recording,source+"-1.caf")).text()).toBe("resumed");
});

test("duplicate input recovery is rejected, stop wins and late acknowledgements are ignored",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const media=new Media("unused");
  const attempts:AudioInput[]=[];
  store.preferences.save({...store.preferences.read(),live:true,autoTranscribe:false,subtitleSource:"mic"});
  const done=Promise.withResolvers<void>();
  media.record=async(directory,_settings,{ready,caption,trackFailed,resumed})=>{
    writeFileSync(join(directory,"speech.ndjson"),'{"count":0}\n');
    ready(done.resolve,{resume:async input=>{ attempts.push(input); }});
    caption?.("mic", [{text:"initial", partial:true}], "");
    trackFailed("mic","lost");
    resumed("mic");
    await done.promise;
    resumed("mic");
    trackFailed("system","drain failed");
  };
  const app=new Meetings(store,media,()=>{});
  app.record(id);
  const job=app.active!;
  const interruption=job.recovery!.id;
  expect(job.live).toBeUndefined();
  expect(app.captions(job.recording)).toEqual({});
  await app.resumeInput(job.recording,interruption);
  expect(job.recovery?.pending).toBeTrue();
  await expect(app.resumeInput(job.recording,interruption)).rejects.toThrow();
  expect(attempts).toEqual(["mic"]);
  app.stop(job.recording);
  expect(job.recovery).toBeUndefined();
  expect(()=>app.resumeInput(job.recording,interruption)).toThrow();
  await waitFor(()=>app.active,undefined);
  expect(job.inputGap).toBeUndefined();
  expect(app.state(id).errors.map(error=>error.message)).toEqual(["マイク：lost","Mac の音声：drain failed"]);
});

test("all inputs ending stops capture controls before the transcript has drained",async()=>{
  using fixture=new LibraryFixture();
  const {root,store,id}=fixture;
  const helper=join(root,"helper");
  writeFileSync(helper,`#!/bin/sh
set -e
printf audio > mic.caf
printf 0 > mic.start
echo '{"count":0}' > speech.ndjson
echo ready
echo '{"source":"system","warning":"lost"}'
echo '{"source":"mic","warning":"disconnected"}'
echo draining
cat >/dev/null
echo '{"source":"system","status":"resumed"}'
echo '{"source":"mic","speechWarning":"incomplete"}'
`,{mode:0o700});
  const states:string[]=[];
  const app=new Meetings(store,new Media(helper),()=>{
    const job=app.active;
    if (job?.phase==="stopping") {
      states.push(job.phase);
      expect(job.recovery).toBeUndefined();
      expect(job.source).toBeUndefined();
      expect(job.inputGap).toBeUndefined();
      expect(()=>app.stop(job.recording)).toThrow();
    }
  });
  app.record(id);
  await waitFor(()=>app.active,undefined);
  expect(states).toContain("stopping");
  expect(app.state(id).errors.map(error=>error.message)).toContain("incomplete");
  expect(fixture.reopen().details(id).recordings[0]).toMatchObject({audio:true,interrupted:true,revisions:[]});
});

test("a notice for a disabled input cannot mark a single-source recording as interrupted",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  store.preferences.save({...store.preferences.read(),source:"mic",autoTranscribe:false});
  const media=new Media("unused");
  media.record=async(directory,_settings,{ready,trackFailed})=>{
    ready(()=>{});
    trackFailed("system","not requested");
    writeFileSync(join(directory,"speech.ndjson"),'{"count":0}\n');
    writeFileSync(join(directory,"mic.caf"),"audio");
    writeFileSync(join(directory,"mic.start"),"0");
  };
  const app=new Meetings(store,media,()=>{});
  app.record(id);
  await waitFor(()=>app.active,undefined);
  expect(app.state(id).errors).toEqual([]);
  expect(fixture.reopen().details(id).recordings[0]).toMatchObject({audio:true,interrupted:false});
});
