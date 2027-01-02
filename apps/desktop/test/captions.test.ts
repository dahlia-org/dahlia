import { expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { appendFileSync, existsSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { Meetings } from "../src/main/meetings";
import { recordingControls, recordingRequests } from "../src/main/recording-requests";
import { Media } from "../src/platform/media";
import { databaseName, Store } from "../src/storage/store";
import { LiveTranscript } from "../src/storage/live-transcript";
import { speechFollow } from "../src/ui/speech-follow";
import { createMeeting, temporaryDirectories, waitFor } from "./fixtures/meetings";

const temporaryDirectory = temporaryDirectories();

test.each([true,false])("reading holds through a pending resize (resize first: %s)",resizeFirst=>{
  const view={scrollHeight:800,clientHeight:300,scrollTop:0};
  let holds=0;
  const follower=speechFollow(view,()=>{holds++;});
  follower.align();
  expect(view.scrollTop).toBe(500);
  view.scrollHeight+=60;
  follower.align();
  expect(view.scrollTop).toBe(560);
  view.clientHeight+=80;
  view.scrollTop=480;
  follower.align();
  expect(holds).toBe(0);
  view.scrollTop=47;
  if (resizeFirst) follower.align(); else follower.reading();
  view.scrollHeight+=90;
  follower.align();
  follower.showLatest();
  expect(holds).toBe(1);
  expect(view.scrollTop).toBe(47);
  speechFollow(view,()=>{holds++;}).align();
  expect(view.scrollTop).toBe(570);
});

test("replacing equally tall pages follows the last row even when layout resets the scroll offset",()=>{
  const view={scrollHeight:800,clientHeight:300,scrollTop:0};
  const follower=speechFollow(view,()=>{throw new Error("unexpected pause");});
  follower.showLatest();
  expect(follower.reading()).toBe(false);
  view.scrollTop=0;
  follower.showLatest();
  expect(view.scrollTop).toBe(500);
});

test("live captions use a separate source and locale and discard stale translations",async()=>{
  const root=temporaryDirectory(), helper=join(root,"helper");
  writeFileSync(helper, `#!/bin/sh
set -e
printf %s "$2" > ../options.json
echo ready
echo '{"source":"mic","lines":[{"text":"ignore","partial":true}],"revision":""}'
echo '{"source":"system","lines":[{"text":"start","partial":true}],"revision":""}'
echo '{"source":"system","lines":[{"text":"next","partial":true}],"revision":""}'
echo '{"source":"system","lines":[{"text":"prior","translationFailed":true,"partial":false},{"text":"next","translation":"次","partial":true}],"revision":""}'
echo '{"source":"system","lines":[{"text":"start","translation":"前","partial":true}],"revision":"previous"}'
cat >/dev/null
printf audio > system.caf
printf 0 > system.start
`,{mode:0o700});
  const store=new Store(root), app=new Meetings(store,new Media(helper),()=>{});
  const settings=store.preferences.read();
  expect(()=>store.preferences.save({...settings,subtitleSegments:100})).toThrow();
  store.preferences.save({...settings,live:true,subtitleLocale:"en-US",subtitleSegments:2,translateCaptions:true,translateTo:"ja-JP",autoTranscribe:false});
  const id=createMeeting(store,"字幕");
  const controls = recordingControls(app);
  expect(Object.keys(controls).sort()).toEqual(["cancel", "captions", "captureWindows", "changeCaptions", "changeInput", "inputLevels", "liveCanvas", "resumeInput", "setCaptionOverlay", "startAutomatic", "stop", "stopAutomatic"]);
  await recordingRequests(app, store).record({id});
  const recording=app.state().job!.recording;
  await waitFor(()=>app.captions(recording).system,"prior\nnext\n次");
  expect(app.active?.captionLocale).toBe("en-US");
  expect(await controls.captions({recording})).toEqual({system:"prior\nnext\n次",translationUnavailable:true});
  expect(await controls.captions({recording:"other"})).toEqual({});
  expect(await Bun.file(join(root,"options.json")).json()).toMatchObject({
    captionDetection:{preferred:"ja-JP",candidates:["ja-JP","en-US"]},
    subtitleLocale:"en-US", subtitleSource:"system", subtitleSegments:2, translateTo:"ja-JP",
  });
  expect(app.captions(recording).mic).toBeUndefined();
  await controls.stop({recording});
  await waitFor(()=>app.state().job,undefined);
  expect(app.captions(recording)).toEqual({});
  store.close();
});

test("live draft keeps only final speech, drains after stop, aligns tracks and survives a new revision and backup",async()=>{
  const root=temporaryDirectory(), helper=join(root,"helper");
  writeFileSync(helper, `#!/bin/sh
set -e
printf %s "$2" > ../options.json
echo ready
echo '{"source":"system","lines":[{"text":"preview","translation":"翻訳","partial":true}],"revision":""}'
echo '{"sequence":1,"line":{"source":"system","text":"second","startMs":0,"endMs":300}}' > speech.ndjson
cat >/dev/null
printf audio > mic.caf
printf audio > system.caf
printf 1 > mic.start
printf 2 > system.start
echo '{"sequence":2,"line":{"source":"mic","text":"first","startMs":50,"endMs":100}}' >> speech.ndjson
echo '{"count":2}' >> speech.ndjson
echo '{"source":"mic","speechWarning":"認識中断"}'
`,{mode:0o700});
  const store=new Store(root), app=new Meetings(store,new Media(helper),()=>{});
  store.preferences.save({...store.preferences.read(),live:false,subtitleLocale:"auto",autoTranscribe:false});
  const id=createMeeting(store,"初版");
  app.record(id);
  const recording=app.active!.recording;
  await waitFor(()=>store.live.page(recording).lines[0]?.text,"second");
  const requests = recordingRequests(app, store);
  const position = await requests.confirmedHead({recording});
  expect(position).toBeGreaterThan(0);
  expect(await requests.confirmed({recording})).toEqual({lines:[{position,source:"system",text:"second"}],earlier:false,newer:false});
  expect(await requests.confirmedHead({recording:"other"})).toBe(0);
  expect((await requests.confirmed({recording:"other"})).lines).toEqual([]);
  const options = await Bun.file(join(root,"options.json")).json();
  expect(options.subtitleSource).toBeUndefined();
  expect(options.translateTo).toBe("");
  expect(options).toMatchObject({subtitleLocale:"auto",captionDetection:{preferred:"ja-JP",candidates:["ja-JP","en-US"]}});
  app.stop(recording);
  await waitFor(()=>app.active,undefined);
  expect(app.state(id).errors[0]?.message).toContain("認識中断");
  expect(app.state(id).recordings[0]?.interrupted).toBeFalse();
  expect(existsSync(join(root,recording,"speech.ndjson"))).toBeFalse();
  expect(store.live.head(recording)).toBe(0);
  expect((await requests.confirmed({recording})).lines).toEqual([]);
  store.recordings.saveTranscript(recording,[{source:"mic",text:"batch",startMs:0,endMs:300}]);
  await store.backups.restore(await store.backups.create());
  for (const {id:meeting} of store.library.search({}).items) {
    const revisions=store.details(meeting).recordings[0]!.revisions;
    expect(revisions.map(item=>item.live)).toEqual([0,1]);
    expect(store.lines(meeting,revisions[1]!.id).lines.map(item=>[item.text,item.startMs])).toEqual([["first",50],["second",1000]]);
  }
  store.close();
});

test("reading earlier finalized speech keeps its position as either input appends", () => {
  const store = new Store(temporaryDirectory());
  const {recording} = store.beginRecording(createMeeting(store,"録音中"));
  const other = store.beginRecording(createMeeting(store,"別の録音")).recording;
  const append = (index:number) => {
    const line = {source:index % 2 ? "mic" as const : "system" as const,startMs:100-index,endMs:100,text:`発話 ${index}`};
    store.live.append(recording,line);
    store.live.append(other,{...line,text:"別の録音"});
  };
  expect(store.live.head(recording)).toBe(0);
  expect(store.live.page(recording)).toEqual({lines:[],earlier:false,newer:false});
  for (let index=1; index<=63; index++) append(index);
  const first = store.live.page(recording);
  expect(first).toMatchObject({earlier:true,newer:false});
  expect(first.lines).toHaveLength(30);
  expect(first.lines[0]).toMatchObject({text:"発話 34",source:"system"});
  expect(first.lines.at(-1)).toMatchObject({text:"発話 63",source:"mic",position:store.live.head(recording)});
  const before = {direction:"before",position:first.lines[0]!.position} as const;
  const middle = store.live.page(recording,before);
  expect(middle).toMatchObject({earlier:true,newer:true});
  append(64);
  expect(store.live.page(recording,before)).toEqual(middle);
  const oldest = store.live.page(recording,{direction:"before",position:middle.lines[0]!.position});
  expect(oldest).toMatchObject({earlier:false,newer:true});
  expect(oldest.lines.map(line=>line.text)).toEqual(["発話 1","発話 2","発話 3"]);
  expect(store.live.page(recording,{direction:"after",position:oldest.lines.at(-1)!.position})).toEqual(middle);
  expect(store.live.page(recording,{direction:"after",position:middle.lines.at(-1)!.position})).toEqual({...first,newer:true});
  expect(store.live.page(recording,{direction:"after",position:first.lines.at(-1)!.position}).lines.map(line=>line.text)).toEqual(["発話 64"]);
  expect(store.live.page(recording).lines.at(-1)?.text).toBe("発話 64");
  for (const position of [-1,2.5,Infinity,Number.MAX_SAFE_INTEGER+1]) {
    expect(()=>store.live.page(recording,{direction:"after",position})).toThrow("表示位置");
  }
  store.close();
});

test("long speech is never split or discarded at the live page text budget", () => {
  const store = new Store(temporaryDirectory());
  const {recording} = store.beginRecording(createMeeting(store,"長い発話"));
  const words = ["first","あ".repeat(66000),"い".repeat(32000),"う".repeat(32000)];
  for (const text of words) store.live.append(recording,{source:"mic",startMs:1,endMs:2,text});
  const last = store.live.page(recording);
  expect(last.lines.map(line => line.text)).toEqual(words.slice(2));
  const middle = store.live.page(recording,{direction:"before",position:last.lines[0]!.position});
  expect(middle.lines.map(line => line.text)).toEqual([words[1]]);
  expect(store.live.page(recording,{direction:"after",position:middle.lines[0]!.position})).toEqual(last);
  store.close();
});

test("failed journal batches roll back together and replay exactly once on recovery", () => {
  const root = temporaryDirectory(), store = new Store(root), id = createMeeting(store,"復旧");
  const {recording,directory} = store.beginRecording(id);
  store.close();
  const file = join(directory,"speech.ndjson");
  const texts = ["保存済み","未保存","失敗","続き"];
  const entries = texts.map((text,i) => JSON.stringify({sequence:i+1,line:{source:"mic",text,startMs:i,endMs:i+1}})+"\n");
  {
    using db = new Database(join(root,databaseName));
    const live = new LiveTranscript(db);
    const read = live.follow(recording,directory);
    writeFileSync(file,entries[0]!);
    expect(read()).toBeTrue();
    db.exec(`CREATE TEMP TRIGGER fail_line BEFORE INSERT ON live_utterances
      WHEN NEW.text='失敗' BEGIN SELECT RAISE(ABORT,'disk full'); END`);
    appendFileSync(file,entries.slice(1).join("")+'{"count":4}\n');
    expect(read).toThrow("disk full");
    expect(read()).toBeFalse();
    expect(live.page(recording).lines.map(line=>line.text)).toEqual([texts[0]]);
  }
  const reopened = new Store(root);
  const revision = reopened.details(id).recordings[0]!.revisions[0]!;
  expect(reopened.lines(id,revision.id).lines.map(line=>line.text)).toEqual(texts);
  expect(existsSync(file)).toBeFalse();
  reopened.close();
});

test("restart replays journal suffix once, including a line split across reads", () => {
  const root = temporaryDirectory(), store = new Store(root), id = createMeeting(store,"復旧");
  const {recording,directory} = store.beginRecording(id);
  const file = join(directory,"speech.ndjson");
  const entry = (sequence:number,text:string) => JSON.stringify({sequence,line:{source:"mic",text,startMs:1,endMs:2}})+"\n";
  const read = store.live.follow(recording,directory);
  writeFileSync(file,entry(1,"発話")+entry(2,"次の発話").slice(0,-2));
  expect(read()).toBeTrue();
  expect(store.live.page(recording).lines.map(line=>line.text)).toEqual(["発話"]);
  appendFileSync(file,'}\n' + entry(3,"最後") + '{"count":3}\n');
  store.close();
  const reopened = new Store(root);
  const revision = reopened.details(id).recordings[0]!.revisions[0]!;
  expect(reopened.lines(id,revision.id).lines.map(item=>item.text)).toEqual(["発話","次の発話","最後"]);
  expect(existsSync(file)).toBeFalse();
  reopened.close();
});

test.each(['', '{bad json}\n', '{"count":2}\n', '{"sequence":3}\n', '{"coun'])('a damaged journal keeps the original and the verified prefix: %s', suffix=>{
  const root=temporaryDirectory(), store=new Store(root), id=createMeeting(store,"中断");
  const {recording,directory}=store.beginRecording(id);
  const file=join(directory,"speech.ndjson");
  writeFileSync(file,'{"sequence":1,"line":{"source":"mic","text":"残す","startMs":0,"endMs":1}}\n'+suffix);
  expect(store.recordings.finish(recording,"finished",{expectJournal:true})).toMatchObject({status:"interrupted",liveComplete:false});
  const result=store.details(id).recordings[0]!;
  expect(result.interrupted).toBeTrue();
  expect(store.lines(id,result.revisions[0]!.id).lines.map(line=>line.text)).toEqual(["残す"]);
  expect(existsSync(file)).toBeTrue();
  store.close();
});

test("restart recovers confirmed speech even without an audio timestamp",()=>{
  const root=temporaryDirectory(), store=new Store(root), id=createMeeting(store,"中断");
  const {recording} = store.beginRecording(id);
  store.live.append(recording,{source:"mic",text:"残す",startMs:100,endMs:200});
  store.close();
  const reopened=new Store(root);
  const revision=reopened.details(id).recordings[0]!.revisions[0]!;
  expect(reopened.lines(id,revision.id).lines[0]).toMatchObject({text:"残す",startMs:null,endMs:null});
  reopened.close();
});
