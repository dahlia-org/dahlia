import { afterEach, expect, test } from "bun:test";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import type { RecordingJob } from "../src/contract/media";
import { exampleCanvas } from "../src/contract/canvas";
import { LiveCanvas } from "../src/main/live-canvas";
import { MeetingErrors } from "../src/main/meeting-errors";
import type { AssistantProvider, Completion } from "../src/contract/provider";
import { Store } from "../src/storage/store";
import { Meetings } from "../src/main/meetings";
import { Media } from "../src/platform/media";
import { waitFor } from "./fixtures/meetings";

const cleanup:(()=>void)[]=[];
afterEach(()=>{ for (const close of cleanup.splice(0)) close(); });

function fixture(complete?:AssistantProvider["complete"],hold?: (signal:AbortSignal)=>Promise<void>) {
  const root=mkdtempSync(join(tmpdir(),"dahlia-canvas-"));
  const store=new Store(root), id=crypto.randomUUID();
  cleanup.push(()=>{store.close();rmSync(root,{recursive:true,force:true});});
  store.materialize({id,title:"Canvas",created:Date.now(),note:"private"});
  store.preferences.save({...store.preferences.read(),imageProvider:"test",imageModel:"vision"});
  const {recording} = store.beginRecording(id);
  store.recordings.started(recording,Date.now()-100);
  const job:RecordingJob={meeting:id,recording,phase:"recording"};
  const requests:Completion[]=[];
  const errors = new MeetingErrors(() => {});
  const media={preview:async (jpeg:Uint8Array)=>Buffer.from(jpeg).toString()};
  const runtime={accountRevision:0,harnessRevisions:{Pi:0,Codex:0,Claude:0}};
  const canvas=new LiveCanvas(store,{get accountRevision(){return runtime.accountRevision;},harnessRevisions:runtime.harnessRevisions,complete:async (input,signal)=>{
    input.beforeSend?.();
    if (hold) await hold(signal);
    input.beforeSend?.();
    input.onDispatch?.();
    const {beforeSend,onDispatch,...request}=input;
    requests.push(request);
    if (complete) return complete(input,signal);
    if (!input.prompt.includes('state="stopped"')) return JSON.stringify(exampleCanvas);
    return input.prompt.startsWith("Current Canvas:") ? JSON.stringify({canvas:exampleCanvas,summary:"まとめ"}) : "まとめ";
  }},media,()=>{},errors);
  const append=(text:string)=>store.live.append(recording,{source:"mic",text,startMs:0,endMs:100});
  const snap=()=>store.addShot(id,Buffer.from("original"),Date.now(),undefined,
    {image:Buffer.from("edited"),crop:{left:0,top:0,right:0.5,bottom:1}});
  return {store,id,job,recording,canvas,runtime,requests,media,append,snap,errors};
}

test("the final Canvas delivery includes speech confirmed while stopping", async()=>{
  const {store,id,recording,canvas,requests,errors}=fixture();
  store.recordings.finish(recording,"interrupted");
  store.preferences.save({...store.preferences.read(),source:"mic",autoTranscribe:false,liveCanvas:true,subtitleLocale:"auto"});
  const media=new Media("unused");
  media.record=async(directory,_,events)=>{
    await new Promise<void>(resolve=>events.ready(resolve));
    writeFileSync(join(directory,"mic.caf"),"audio");
    writeFileSync(join(directory,"mic.start"),"0");
    writeFileSync(join(directory,"speech.ndjson"),'{"sequence":1,"line":{"source":"mic","text":"last words","startMs":0,"endMs":100}}\n{"count":1}\n');
  };
  const app=new Meetings(store,media,()=>{},{canvas,errors});
  app.record(id);
  app.stop(app.active!.recording);
  await waitFor(()=>app.active,undefined);
  await canvas.tick();
  expect(requests[0]?.prompt).toContain("\nlast words\n</transcript>");
  expect(requests[0]?.prompt).toContain('state="stopped"');
  const revision=store.details(id).recordings[0]!.revisions[0]!;
  expect(store.lines(id,revision.id).lines.map(line=>line.text)).toEqual(["last words"]);
});

test("live Canvas follows the selected image harness revision",()=>{
  const {canvas,job,runtime,id}=fixture();
  canvas.enable(job);
  runtime.harnessRevisions.Codex=++runtime.accountRevision;
  canvas.sync();
  expect(canvas.state(id).canvasRecording).toBe(job.recording);
  runtime.harnessRevisions.Pi=++runtime.accountRevision;
  canvas.sync();
  expect(canvas.state(id).canvasRecording).toBeUndefined();
});

test("disabling a queued live update aborts it without advancing the speech cursor",async()=>{
  const gate=Promise.withResolvers<void>();
  let pending:AbortSignal|undefined;
  const {canvas,store,id,job,requests,append}=fixture(undefined,async signal=>{pending=signal;await gate.promise;});
  canvas.enable(job);
  append("queued");
  const update=canvas.tick();
  canvas.disable(id);
  expect(pending?.aborted).toBe(true);
  gate.resolve();
  await update;
  expect(requests).toHaveLength(0);
  expect(store.assistant.conversations({id},canvas.state(id).canvasThread).messages).toHaveLength(1);
  canvas.enable(job);
  await canvas.tick();
  expect(requests[0]?.background).toBe(true);
  expect(requests[0]?.prompt).toContain("queued");
});

test("hiding a queued image removes it before retry, without sending the obsolete preview",async()=>{
  const waiting=Promise.withResolvers<void>();
  const gate=Promise.withResolvers<void>();
  const {canvas,store,id,job,requests,append,snap}=fixture(undefined,async()=>{waiting.resolve();await gate.promise;});
  canvas.enable(job);
  const shot=snap();
  append("kept");
  const update=canvas.tick();
  await waiting.promise;
  store.documents.annotate({id,shot,caption:"",hidden:true});
  gate.resolve();
  await update;
  expect(requests).toHaveLength(0);
  await canvas.tick();
  expect(requests[0]?.images).toEqual([]);
  expect(requests[0]?.prompt).toContain("kept");
});

test("disabling live updates after dispatch preserves the in-flight result",async()=>{
  const gate=Promise.withResolvers<string>();
  const {canvas,store,id,job,append}=fixture(()=>gate.promise);
  canvas.enable(job);
  append("delivered");
  const update=canvas.tick();
  canvas.disable(id);
  gate.resolve(JSON.stringify(exampleCanvas));
  await update;
  expect(store.documents.current({id,kind:"canvas"})).toBeTruthy();
  expect(canvas.processing).toBe(false);
});

test("resuming and freezing while an earlier delivery finishes does not repeat its speech",async()=>{
  const gate=Promise.withResolvers<string>();
  const {canvas,id,job,append,requests}=fixture(()=>gate.promise);
  canvas.enable(job);
  append("delivered");
  const update=canvas.tick();
  canvas.disable(id);
  canvas.enable(job);
  append("next");
  canvas.freeze(job);
  gate.resolve(JSON.stringify(exampleCanvas));
  await update;
  await canvas.tick();
  expect(requests[1]?.prompt.split("<previous_transcript>")[0]).not.toContain("delivered");
  expect(requests[1]?.prompt).toContain("next");
});

test("starting mid-recording sends finalized speech but only subsequent visible edited images",async ()=>{
  const {store,id,job,recording,canvas,requests,append,snap}=fixture();
  const earlier=snap();
  append("<a>&\nnext");
  canvas.enable(job);
  const hidden=snap(),visible=snap();
  store.documents.annotate({id,shot:hidden,hidden:true,caption:""});
  await canvas.tick();
  expect(requests[0]).toMatchObject({thinking:"low",model:"vision",images:["edited"]});
  expect(requests[0]!.prompt).toBe(`Current Canvas: none\n<transcript meeting_id="mtg_${id}">\n&lt;a&gt;&amp; next\n</transcript>\n<screenshot id="att_${visible}"/>`);
  expect(requests[0]!.prompt).not.toContain(earlier);
  expect(JSON.parse(store.documents.read({id,kind:"canvas"}).body)).toEqual(exampleCanvas);
  for (let index=0;index<301;index++) append(`line-${index}`);
  canvas.freeze(job);
  store.recordings.finish(recording,"finished");
  await canvas.tick();
  expect(requests[1]!.prompt.match(/line-/g)).toHaveLength(300);
  expect(requests[1]!.prompt).not.toContain("stopped");
  await canvas.tick();
  expect(requests[2]!.prompt).toEndWith(`line-300\n</transcript>\n<recording meeting_id="mtg_${id}" state="stopped"/>`);
  expect(canvas.state(id).canvasRecording).toBeUndefined();
  expect(canvas.state(id).canvasThread).toBeTruthy();
  expect(store.assistant.conversations({id},canvas.state(id).canvasThread).messages.at(-1)?.body).toBe("まとめ");
});

test("resuming preserves the cursor; stop alone summarizes delivered speech without a new Canvas",async ()=>{
  const {store,id,job,recording,canvas,requests,append}=fixture();
  canvas.enable(job);
  const thread=job.canvasThread;
  append("one");
  await canvas.tick();
  canvas.disable(id);
  append("two");
  canvas.enable(job);
  expect(job.canvasThread).toBe(thread);
  await canvas.tick();
  expect(requests[1]!.prompt).not.toContain("\none\n");
  expect(requests[1]!.prompt).toContain("\ntwo\n");
  const current=store.documents.read({id,kind:"canvas"}).current;
  canvas.freeze(job);
  store.recordings.finish(recording,"finished");
  await canvas.tick();
  expect(requests[2]!.prompt).toContain("<previous_transcript>\none\ntwo\n</previous_transcript>");
  expect(store.documents.read({id,kind:"canvas"}).current).toBe(current);
  expect(store.assistant.conversations({id},thread).messages.at(-1)?.body).toBe("まとめ");
});

test("OCR does not drop a queued screenshot but a new crop invalidates its preview",async ()=>{
  const {store,id,job,canvas,requests,media,snap}=fixture();
  canvas.enable(job);
  let shot=snap();
  media.preview=async ()=>{
    store.editImage(id,shot,0,{left:0,top:0,right:0.5,bottom:1},Buffer.from("edited"),"ocr");
    return "edited";
  };
  await canvas.tick();
  expect(requests[0]!.images).toEqual(["edited"]);
  shot=snap();
  media.preview=async ()=>{store.editImage(id,shot,0,null,null,"ocr");return "stale";};
  await canvas.tick();
  expect(requests).toHaveLength(1);
});

test("a retry cannot replace a concurrent manual Canvas edit",async ()=>{
  const manual=JSON.stringify({...exampleCanvas,name:"edited"});
  const {store,id,job,canvas,requests,append,errors}=fixture(async ()=>{
    store.documents.save({id,kind:"canvas",base:null,body:manual});
    return JSON.stringify(exampleCanvas);
  });
  canvas.enable(job);
  append("one");
  await canvas.tick();
  await canvas.tick();
  expect(requests).toHaveLength(1);
  expect(errors.get(id, "liveCanvas")).toBeTruthy();
  expect(JSON.parse(store.documents.read({id,kind:"canvas"}).body).name).toBe("edited");
});

test("hiding or stopping during image preparation prevents handoff",async ()=>{
  const {store,id,job,canvas,requests,media,snap}=fixture();
  canvas.begin(job,true);
  const shot=snap();
  media.preview=async ()=>{store.documents.annotate({id,shot,caption:"",hidden:true});return "hidden";};
  await canvas.tick();
  snap();
  media.preview=async ()=>{canvas.disable(id);return "stale";};
  await canvas.tick();
  expect(requests).toHaveLength(0);
});

test("restarting Live Canvas after launch failures includes the unsent speech",async()=>{
  let offline=true;
  const {job,canvas,requests,append}=fixture(undefined,async()=>{if (offline) throw new Error("offline");});
  canvas.enable(job);
  append("unsent speech");
  await canvas.tick();
  await canvas.tick();
  expect(job.canvasThread).toBeUndefined();
  offline=false;
  canvas.enable(job);
  await canvas.tick();
  expect(requests[0]?.prompt).toContain("unsent speech");
});

test("retry retains the original batch and stops on two consecutive failures",async ()=>{
  const {id,job,canvas,requests,append,errors}=fixture(async ()=>{throw new Error("offline");});
  canvas.enable(job);
  append("first");
  await canvas.tick();
  append("second");
  await canvas.tick();
  await canvas.tick();
  expect(requests).toHaveLength(2);
  expect(requests[1]).toEqual(requests[0]);
  expect(errors.get(id, "liveCanvas")).toBeTruthy();
  expect(job.canvasThread).toBeUndefined();
  canvas.enable(job);
  await canvas.tick();
  expect(requests[2]?.prompt).toContain("first");
});

test("interrupting an answer skips that batch but keeps receiving new speech",async ()=>{
  const {id,job,canvas,requests,append}=fixture(async (input,signal)=>{
    if (input.prompt.includes("first")) await new Promise<void>(resolve=>signal.addEventListener("abort",()=>resolve()));
    return JSON.stringify(exampleCanvas);
  });
  canvas.enable(job);
  append("first");
  const delivering=canvas.tick();
  canvas.interrupt(id);
  await delivering;
  append("second");
  await canvas.tick();
  expect(requests[1]!.prompt).toContain("second");
  expect(requests[1]!.prompt).not.toContain("first");
  expect(canvas.state(id).canvasRecording).toBe(job.recording);
});
