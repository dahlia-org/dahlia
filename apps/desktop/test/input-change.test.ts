import { expect, test } from "bun:test";
import { writeFileSync } from "node:fs";
import { join } from "node:path";
import type { AudioInput, InputSelection } from "../src/contract/media";
import { Meetings } from "../src/main/meetings";
import { recordingControls, recordingRequests } from "../src/main/recording-requests";
import type { CaptureEvents, InputChange } from "../src/platform/audio-capture";
import { Media } from "../src/platform/media";
import { LibraryFixture } from "./fixtures/library";
import { waitFor } from "./fixtures/meetings";

function session(fixture:LibraryFixture, source:AudioInput | "both" = "mic") {
  const {store,id}=fixture;
  const media=new Media("unused");
  const changes:InputChange[]=[];
  const done=Promise.withResolvers<void>();
  let capture!:CaptureEvents;
  store.preferences.save({...store.preferences.read(),source,live:true,autoTranscribe:false});
  media.record=async(directory,_settings,events)=>{
    capture=events;
    events.ready(done.resolve,{resume:async()=>{},changeInput:async input=>{
      if (input.microphone==="broken") throw new Error("write failed");
      changes.push(input);
    }});
    await done.promise;
    writeFileSync(join(directory,"mic.caf"),"audio");
    writeFileSync(join(directory,"mic.start"),"0");
  };
  const app=new Meetings(store,media,()=>{});
  app.record(id);
  const job=app.active!;
  const main=recordingRequests(app,store), panel=recordingControls(app);
  const select=(input:InputSelection)=>({...input,recording:job.recording,expected:job.inputs!.revision});
  const acknowledge=(applied=true)=>{
    const {source,revision}=changes.at(-1)!;
    capture.inputChanged(source,revision,applied);
  };
  return {app,job,capture,changes,main,panel,select,acknowledge};
}

test("switch only after native confirmation, preserve the other preview and reject stale controls",async()=>{
  using fixture=new LibraryFixture();
  const {app,job,capture,changes,main,panel,select,acknowledge}=session(fixture);
  try {
    const add=select({source:"system",enabled:true});
    expect(()=>main.changeInput({...add,recording:"old"})).toThrow();
    for (const invalid of [select({source:"mic",enabled:false}),select({source:"mic",enabled:true}),
      select({source:"mic",enabled:true,microphone:""}),select({source:"mic",enabled:true,microphone:"a\0b"}),
      select({source:"mic",enabled:true,microphone:"\ud800"}),{...add,microphone:"other"}]) {
      await expect(Promise.resolve(panel.changeInput(invalid))).rejects.toThrow();
    }
    expect(changes).toHaveLength(0);
    await panel.changeInput(add);
    expect(job.inputs?.pending).toBe("system");
    await expect(Promise.resolve(main.changeInput(add))).rejects.toThrow();
    capture.inputChanged("system","old",true);
    capture.inputChanged("mic",changes[0]!.revision,true);
    expect(job.source).toBe("mic");
    acknowledge();
    capture.caption?.("mic", [{text:"first", partial:true}], "");
    capture.caption?.("system", [{text:"second", partial:true}], "");
    capture.level("mic",42);
    capture.level("system",81);
    expect(job.live).toBe("system");
    expect(app.captions(job.recording)).toEqual({system:"second"});
    await main.changeInput(select({source:"mic",enabled:true,microphone:"USB"}));
    expect(job.inputs?.microphone).toBe("");
    acknowledge();
    expect(job.inputs?.microphone).toBe("USB");
    expect(app.captions(job.recording)).toEqual({system:"second"});
    expect(app.inputLevels(job.recording)).toEqual({system:81});
    await panel.changeInput(select({source:"system",enabled:false}));
    acknowledge();
    expect(job.source).toBe("mic");
    expect(job.live).toBe("mic");
    expect(job.recovery).toBeUndefined();
    expect(app.inputLevels(job.recording)).toEqual({});
    await expect(Promise.resolve(main.changeInput(add))).rejects.toThrow();
    await main.stop({recording:job.recording});
    await waitFor(()=>app.active,undefined);
  } finally { await app.shutdown(); }
  const store=fixture.reopen();
  expect(store.preferences.read()).toMatchObject({source:"mic",microphone:""});
  expect(store.details(fixture.id).recordings[0]).toMatchObject({interrupted:true,missingTrack:"Mac"});
});

for (const only of ["mic","system"] as const) test(`captions follow a deliberate switch to ${only} and back`,async()=>{
  using fixture=new LibraryFixture();
  const other=only==="mic" ? "system" : "mic";
  const {store}=fixture;
  store.preferences.save({...store.preferences.read(),subtitleSource:other});
  const {app,job,capture,main,select,acknowledge}=session(fixture,"both");
  try {
    await main.changeInput(select({source:other,enabled:false}));
    expect(job.live).toBe(other);
    acknowledge(false);
    expect(job.live).toBe(other);
    await main.changeInput(select({source:other,enabled:false}));
    acknowledge();
    expect(job.live).toBe(only);
    capture.caption(only,[{text:"solo",partial:true}],"");
    expect(app.captions(job.recording)).toEqual({[only]:"solo"});
    await main.changeInput(select({source:other,enabled:true,microphone:other==="mic" ? "" : undefined}));
    acknowledge();
    expect(job.live).toBe(other);
    expect(app.captions(job.recording)).toEqual({});
  } finally { await app.shutdown(); }
});

for (const initial of ["system","mic"] as const) test(`adding the other input while ${initial} drops preserves the dual-input preference`,async()=>{
  using fixture=new LibraryFixture();
  const added=initial==="system" ? "mic" : "system";
  const {store}=fixture;
  store.preferences.save({...store.preferences.read(),subtitleSource:initial});
  const {app,job,capture,main,select,acknowledge}=session(fixture,initial);
  try {
    await main.changeInput(select({source:added,enabled:true,microphone:added==="mic" ? "" : undefined}));
    capture.trackFailed(initial,"lost");
    acknowledge();
    expect(job.source).toBe(added);
    expect(job.live).toBeUndefined();
    capture.caption(added,[{text:"hidden",partial:true}],"");
    expect(app.captions(job.recording)).toEqual({});
    await main.resumeInput({recording:job.recording,interruption:job.recovery!.id});
    capture.resumed(initial);
    expect(job.live).toBe(initial);
  } finally { await app.shutdown(); }
});

test("rejection and write failure keep the active device; a lost device can be replaced; stop beats late changes",async()=>{
  using fixture=new LibraryFixture();
  const {app,job,capture,main,panel,select,acknowledge}=session(fixture,"both");
  const choose=(microphone:string)=>main.changeInput(select({source:"mic",enabled:true,microphone}));
  try {
    await expect(Promise.resolve(choose("broken"))).rejects.toThrow("write failed");
    await choose("unplugged");
    acknowledge(false);
    expect(app.state(fixture.id).errors[0]?.message).toContain("録音元を変更できません");
    expect(job.source).toBe("both");
    expect(job.inputs?.microphone).toBe("");
    await choose("new");
    capture.trackFailed("mic","disconnected");
    acknowledge();
    expect(job.source).toBe("system");
    const retry={recording:job.recording,interruption:job.recovery!.id};
    await choose("alternate");
    await expect(Promise.resolve(panel.resumeInput(retry))).rejects.toThrow();
    acknowledge();
    expect(job.inputGap).toBeTrue();
    expect(job.inputs?.microphone).toBe("alternate");
    expect(app.state(fixture.id).errors).toEqual([]);
    await panel.changeInput(select({source:"mic",enabled:false}));
    await main.stop({recording:job.recording});
    acknowledge();
    expect(job.inputs).toBeUndefined();
    expect(job.source).toBe("both");
  } finally { await app.shutdown(); }
});

test("native protocol accepts a single JSON line per change and retains all selected sources on reopen",async()=>{
  using fixture=new LibraryFixture();
  const {store,root,id}=fixture;
  const helper=join(root,"helper");
  writeFileSync(helper,`#!${process.execPath}
import {writeFileSync} from "node:fs";
import {createInterface} from "node:readline";
writeFileSync("speech.ndjson",'{"count":0}\\n');
writeFileSync("system.start","1");
writeFileSync("system.caf","first");
console.log("ready");
for await (const line of createInterface({input:process.stdin})) {
  const {source,enabled,microphone,revision}=JSON.parse(line);
  if (source==="mic" && enabled && microphone==="USB\\nMic") {
    writeFileSync("mic.start","4");
    writeFileSync("mic.caf","second");
  }
  console.log(JSON.stringify({source,status:microphone==="gone" ? "rejected" : "changed",revision}));
}
`,{mode:0o700});
  store.preferences.save({...store.preferences.read(),source:"system",autoTranscribe:false});
  const app=new Meetings(store,new Media(helper),()=>{});
  try {
    app.record(id);
    const job=app.active!;
    await waitFor(()=>job.phase,"recording");
    for (const microphone of ["gone","USB\nMic"]) {
      await app.changeInput({recording:job.recording,expected:job.inputs!.revision,source:"mic",enabled:true,microphone});
      await waitFor(()=>job.inputs?.pending,undefined);
      expect(job.source).toBe(microphone==="gone" ? "system" : "both");
    }
    expect(app.state(id).errors).toEqual([]);
    app.stop(job.recording);
    await waitFor(()=>app.active,undefined);
  } finally { await app.shutdown(); }
  const recording=fixture.reopen().details(id).recordings[0]!;
  expect(recording).toMatchObject({audio:true,interrupted:false});
  expect(recording.audioProblem).toBeUndefined();
  expect(recording.missingTrack).toBeUndefined();
});
