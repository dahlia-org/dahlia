import { expect, test, afterEach } from "bun:test";
import { Database } from "bun:sqlite";
import { mkdtempSync, rmSync, writeFileSync, mkdirSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { Meetings } from "../src/main/meetings";
import { Media } from "../src/platform/media";
import { resetDevelopmentData } from "../dev";
import type { Utterance } from "../src/contract/api";
import { Store } from "../src/storage/store";
import { withDataDirectory } from "../src/storage/directory";

function create(store: Store, title: string) {
  const id = crypto.randomUUID();
  store.materialize({id, title, created: Date.now(), note:""});
  return id;
}

const roots: string[] = [];
function temporaryDirectory() {
  const path = mkdtempSync(join(tmpdir(), "dahlia-bun-"));
  roots.push(path);
  return path;
}
afterEach(() => {
  for (const path of roots.splice(0)) rmSync(path, {recursive:true, force:true});
});

async function waitFor(read: () => unknown, expected: unknown) {
  for (let i = 0; i < 200 && read() !== expected; i++) await Bun.sleep(10);
  expect(read()).toBe(expected);
}

test("recordings are independent and screenshot denial cannot stop recording or transcription", async () => {
  const root = temporaryDirectory();
  const helper = join(root, "helper");
  writeFileSync(helper, `#!/bin/sh
set -e
if [ "$1" = record ]; then
  echo ready
  cat >/dev/null
  printf audio > mic.caf
  printf 0 > mic.start
else
  test -f mic.caf
  echo '[{"source":"mic","startMs":0,"endMs":10,"text":"こんにちは"},{"source":"system","startMs":20,"endMs":33,"text":"はい"}]'
fi
`, {mode:0o700});
  const store = new Store(root);
  const media = new Media(helper);
  media.screenshot = async () => { throw new Error("denied"); };
  const events: string[] = [];
  const app = new Meetings(store, media, id => events.push(id));
  const id = create(store, " 朝会 ");
  const other = create(store, "別会議");
  expect(() => app.record("../other")).toThrow();
  for (let i = 0; i < 2; i++) {
    app.record(id);
    expect(() => app.record(id)).toThrow();
    await waitFor(() => app.state().job?.phase, "recording");
    const recording = app.state().job!.recording;
    await expect(app.capture(id)).rejects.toThrow("denied");
    expect(app.state(other).job?.phase).toBe("recording");
    expect(() => app.stop("wrong")).toThrow();
    app.stop(recording);
    await waitFor(() => app.state().job, undefined);
    const revision = app.state(id).recordings[i]!.revisions[0]!.id;
    expect(store.lines(id, revision).lines.map(line => [line.source,line.startMs,line.endMs,line.text])).toEqual([
      ["mic",0,10,"こんにちは"],["system",20,33,"はい"],
    ]);
  }
  expect(events.length).toBeGreaterThanOrEqual(6);
  const [first, second] = app.state(id).recordings;
  expect(first!.id).not.toBe(second!.id);
  expect(() => app.transcribe(other, first!.id)).toThrow();
  writeFileSync(helper, "#!/bin/sh\necho unavailable >&2\nexit 1\n");
  app.transcribe(id, first!.id);
  await waitFor(() => app.state(id).error, "unavailable");
  store.close();
  const reopened = new Store(root);
  expect(reopened.details(id).meeting?.title).toBe("朝会");
  expect(reopened.details(id).recordings).toEqual([first, second]);
  expect(await Bun.file(join(root, first!.id, "mic.caf")).text()).toBe("audio");
  reopened.close();
});

test("screenshot stays with the requested meeting across selection changes and restart", async () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const media = new Media("unused");
  const pending = Promise.withResolvers<Uint8Array<ArrayBuffer>>();
  media.screenshot = async () => ({jpeg: await pending.promise, created: 50});
  const app = new Meetings(store, media, () => {});
  const id = create(store, "A");
  const capturing = app.capture(id);
  const other = create(store, "B");
  expect(app.state(other).meeting?.id).toBe(other);
  pending.resolve(new Uint8Array([255,216,255,217]));
  await capturing;
  store.close();
  const reopened = new Store(root);
  const shot = reopened.details(id).shots[0]!;
  expect(reopened.image(id, shot.id)).toBe("data:image/jpeg;base64,/9j/2Q==");
  expect(reopened.details(other).shots).toEqual([]);
  expect(() => reopened.image(other, shot.id)).toThrow();
  reopened.close();
});

test("legacy transcripts and interrupted recordings remain accessible", () => {
  const root = temporaryDirectory();
  const db = new Database(join(root, "dahlia-electrobun.sqlite"));
  db.exec("CREATE TABLE meetings(id TEXT PRIMARY KEY,title TEXT,created INTEGER,transcript TEXT); INSERT INTO meetings VALUES('old','A',1,'保存済み')");
  db.close();
  mkdirSync(join(root, "old"));
  writeFileSync(join(root, "old", "mic.caf"), "legacy");
  const store = new Store(root);
  const recording = store.begin("old");
  writeFileSync(join(root, recording, "system.caf"), "partial");
  store.close();
  const reopened = new Store(root);
  const [legacy, interrupted] = reopened.details().recordings;
  expect(legacy?.audioProblem).toContain("録音開始時刻");
  expect(legacy?.missingTrack).toBe("Mac");
  expect(interrupted?.missingTrack).toBe("マイク");
  expect(() => reopened.directory("old",legacy!.id)).toThrow("録音開始時刻");
  expect(reopened.lines("old", legacy!.revisions[0]!.id).lines[0]?.text).toBe("保存済み");
  expect(interrupted).toMatchObject({id:recording, audio:true, interrupted:true, revisions:[]});
  reopened.close();
});

test("a failed screenshot cannot cancel an in-flight transcript", async () => {
  const store = new Store(temporaryDirectory());
  const id = create(store, "会議");
  const recording = store.begin(id);
  const result = Promise.withResolvers<Utterance[]>();
  const app = new Meetings(store, {
    record: async () => { throw new Error("unexpected recording"); },
    transcribe: () => result.promise,
    screenshot: async () => { throw new Error("cancelled"); },
  }, () => {});
  app.transcribe(id, recording);
  await expect(app.capture(id)).rejects.toThrow("cancelled");
  expect(app.state().job?.phase).toBe("transcribing");
  result.resolve([{source:"system",startMs:10,endMs:20,text:"確定"}]);
  await waitFor(() => app.state().job, undefined);
  expect(store.lines(id, app.state().recordings[0]!.revisions[0]!.id).lines[0]?.text).toBe("確定");
  expect(app.state().shots).toEqual([]);
  store.close();
});

test("v1 migration retains both legacy texts, screenshots and audio segments across reopens", () => {
  const root = temporaryDirectory();
  const path = join(root,"dahlia-electrobun.sqlite");
  const old = new Database(path);
  old.exec(`
    PRAGMA user_version=1;
    CREATE TABLE meetings(id TEXT PRIMARY KEY,title TEXT,created INTEGER,transcript TEXT);
    CREATE TABLE recordings(id TEXT PRIMARY KEY,meeting TEXT REFERENCES meetings(id),created INTEGER,transcript TEXT);
    CREATE TABLE screenshots(id TEXT PRIMARY KEY,meeting TEXT REFERENCES meetings(id),created INTEGER,jpeg BLOB);
    CREATE INDEX recordings_by_meeting ON recordings(meeting,created);
    INSERT INTO meetings VALUES ('a','A',1,'初版');
    INSERT INTO recordings VALUES ('a','a',1,'再生成');
    INSERT INTO screenshots VALUES ('s','a',2,x'ff');
  `);
  old.close();
  mkdirSync(join(root, "a"));
  for (const [stem, time] of [["mic", "7.5"],["mic-1","307.5"],["system","8.0"]]) {
    writeFileSync(join(root,"a",stem+".caf"), "data");
    writeFileSync(join(root,"a",stem+".start"), time!);
  }
  const store = new Store(root);
  const {recordings,shots} = store.details("a");
  expect(shots[0]).toMatchObject({id:"s",created:2,recording:null,offsetMs:null});
  expect(recordings[0]!.revisions.map(r => store.lines("a",r.id).lines[0]?.text)).toEqual(["再生成","初版"]);
  const other = create(store, "B");
  expect(store.lines(other,recordings[0]!.revisions[0]!.id).lines).toEqual([]);
  store.save("a", [{source:"mic",startMs:3,endMs:200,text:"最新"}]);
  store.close();
  const opened = new Store(root);
  expect(opened.details("a").recordings[0]!.revisions.map(r=>opened.lines("a",r.id).lines[0]?.text))
    .toEqual(["最新","再生成","初版"]);
  opened.close();
  const db = new Database(path, {readonly:true});
  expect(db.query("PRAGMA foreign_key_check").all()).toEqual([]);
  expect(db.query("SELECT count(DISTINCT workspace) n FROM meetings").get()).toEqual({n:1});
  expect(db.query("SELECT start_ms FROM audio_segments ORDER BY start_ms").all())
    .toEqual([{start_ms:0},{start_ms:500},{start_ms:300000}]);
  db.close();
});

test("shot time links only to the active recording in the same meeting", () => {
  const store = new Store(temporaryDirectory());
  const a = create(store, "A"), b = create(store, "B");
  const recording = store.begin(a);
  store.started(recording,1000);
  store.addShot(a,new Uint8Array([1]),1200);
  store.addShot(b,new Uint8Array([2]),1200);
  expect(store.details(a).shots[0]).toMatchObject({recording, offsetMs:200});
  expect(store.details(b).shots[0]?.recording).toBeNull();
  store.stopped(recording,1300);
  store.addShot(a,new Uint8Array([3]),1300);
  expect(store.details(a).shots[0]?.recording).toBeNull();
  store.finish(recording,"finished");
  store.addShot(a,new Uint8Array([4]),1400);
  store.addShot(a,new Uint8Array([5]),1250);
  const shots = store.details(a).shots;
  expect(shots[0]?.recording).toBeNull();
  expect(shots[2]).toMatchObject({recording,offsetMs:250});
  store.close();
});

test("dev reset refuses a busy database, archives the entire data directory and starts empty", () => {
  const home = temporaryDirectory();
  const root = join(home,"Library/Application Support/Dahlia Bun");
  expect(resetDevelopmentData(home)).toBeUndefined();
  const store = new Store(root);
  const id = create(store, "keep");
  const rec = store.begin(id);
  writeFileSync(join(root,rec,"mic.caf"),"original");
  expect(() => resetDevelopmentData(home)).toThrow("Close Dahlia Bun");
  store.close();
  const backup = resetDevelopmentData(home)!;
  const fresh = new Store(root);
  expect(fresh.details().list).toEqual([]);
  fresh.close();
  const archived = new Store(backup);
  expect(archived.details().meeting?.id).toBe(id);
  expect(archived.details().recordings[0]?.audio).toBeTrue();
  archived.close();
});

test("missing audio cannot silently replace a complete transcript", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const meeting = create(store, "A");
  const recording = store.begin(meeting);
  const dir = store.directory(meeting,recording);
  writeFileSync(join(dir,"mic.caf"),"first");
  writeFileSync(join(dir,"mic-1.caf"),"second");
  writeFileSync(join(dir,"mic.start"),"0");
  writeFileSync(join(dir,"mic-1.start"),"300");
  store.finish(recording,"finished");
  store.save(recording,[{text:"complete",source:"mic",startMs:0,endMs:100}]);
  rmSync(join(dir,"mic-1.caf"));
  expect(() => store.directory(meeting,recording)).toThrow("一部");
  const revision = store.details(meeting).recordings[0]!.revisions[0]!;
  expect(store.lines(meeting,revision.id).lines[0]?.text).toBe("complete");
  store.close();
});

test("failed migration rolls back without replacing the source tables", () => {
  const path = temporaryDirectory();
  const file = join(path, "dahlia-electrobun.sqlite");
  const db = new Database(file);
  db.exec(`CREATE TABLE meetings(id TEXT PRIMARY KEY,title TEXT,created INTEGER,transcript TEXT);
    INSERT INTO meetings VALUES('bad',NULL,1,'keep'); PRAGMA user_version=1;`);
  db.close();
  expect(() => new Store(path)).toThrow();
  const old = new Database(file,{readonly:true});
  expect(old.query("PRAGMA user_version").get()).toEqual({user_version:1});
  expect(old.query("SELECT transcript FROM meetings").get()).toEqual({transcript:"keep"});
  old.close();
});

test("drafts stay out of SQLite until the first title or note and keep their identity", async () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const media = new Media("unused");
  media.screenshot = async () => { throw new Error("cancel"); };
  const app = new Meetings(store, media, () => {});
  const empty = app.newDraft().meeting!;
  expect(app.state(empty.id).meeting).toEqual(empty);
  app.edit({id:empty.id, title:" ", note:"\n"});
  await expect(app.capture(empty.id)).rejects.toThrow("cancel");
  expect(store.details().list).toEqual([]);
  const page = app.newDraft().meeting!;
  expect(page.id).not.toBe(empty.id);
  expect(() => app.edit({...page, title:"a".repeat(121)})).toThrow();
  expect(store.details().list).toEqual([]);
  const note = "確認事項\n次回";
  app.edit({...page, note});
  expect(store.details().meeting).toEqual({...page, note, title:"新しいミーティング"});
  app.edit({...page, note, title:"打ち合わせ"});
  const second = app.newDraft().meeting!;
  app.edit({...second, title:"次の会議"});
  app.newDraft();
  store.close();
  const reopened = new Store(root);
  expect(reopened.details(page.id).meeting).toEqual({...page, note, title:"打ち合わせ"});
  expect(reopened.details().list).toEqual([
    {id:second.id, title:"次の会議", created:second.created},
    {id:page.id, title:"打ち合わせ", created:page.created},
  ]);
  reopened.close();
});

test("a pending capture cannot replace edits or the next draft", async () => {
  const store = new Store(temporaryDirectory());
  const media = new Media("unused");
  const pending = Promise.withResolvers<Uint8Array<ArrayBuffer>>();
  media.screenshot = async () => ({jpeg:await pending.promise, created:Date.now()});
  const app = new Meetings(store, media, () => {});
  const page = app.newDraft().meeting!;
  const capture = app.capture(page.id);
  app.edit({...page, note:"撮影中"});
  const next = app.newDraft().meeting!;
  pending.resolve(new Uint8Array([255,216,255,217]));
  await capture;
  expect(app.state(next.id).meeting).toEqual(next);
  expect(app.state(page.id).shots).toHaveLength(1);
  expect(app.state(page.id).meeting?.note).toBe("撮影中");
  expect(store.details().list).toHaveLength(1);
  store.close();
});

test("v2 meetings gain an empty note without a reset", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = create(store,"既存会議");
  store.close();
  const db = new Database(join(root,"dahlia-electrobun.sqlite"));
  db.exec("ALTER TABLE meetings DROP COLUMN note; PRAGMA user_version=2;");
  db.close();
  const upgraded = new Store(root);
  expect(upgraded.details(id).meeting).toMatchObject({id,title:"既存会議",note:""});
  upgraded.close();
});

test("replay the latest edit after closing during a save, isolated by database", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const app = new Meetings(store, new Media("unused"), () => {});
  const {workspace, meeting} = app.newDraft();
  const page = {...meeting!, title:"最終", note:"最後の入力"};
  store.close();
  const reopened = new Store(root);
  reopened.recover(workspace, page);
  reopened.recover(workspace, {...page,note:"更新"});
  expect(reopened.details().list).toHaveLength(1);
  expect(reopened.details().meeting).toEqual({...page,note:"更新"});
  reopened.close();
  const other = new Store(temporaryDirectory());
  expect(() => other.recover(workspace,page)).toThrow("保存先");
  expect(other.details().list).toHaveLength(0);
  other.close();
});

test("cancel a stalled helper without replacing the previous transcript, then retry", async () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = create(store,"会議");
  const recording = store.begin(id);
  const helper = join(root,"helper");
  writeFileSync(helper,"#!/bin/sh\nexec sleep 20\n",{mode:0o700});
  const app = new Meetings(store,new Media(helper),()=>{});
  store.save(recording,[{source:"mic",text:"保存済み",startMs:1,endMs:2}]);
  app.transcribe(id,recording);
  expect(() => app.cancel("other")).toThrow();
  app.cancel(recording);
  await waitFor(() => app.state().job,undefined);
  expect(app.state().error).toContain("中止");
  expect(app.state().recordings[0]?.revisions).toHaveLength(1);
  writeFileSync(helper,`#!/bin/sh\necho '[{"source":"mic","text":"再試行","startMs":0,"endMs":5}]'\n`);
  app.transcribe(id,recording);
  await waitFor(() => app.state().job,undefined);
  expect(app.state().recordings[0]?.revisions).toHaveLength(2);
  store.close();
});

test("startup and reset exclude each other before the meeting database opens", () => {
  const home = temporaryDirectory();
  withDataDirectory(home, () => {
    expect(() => resetDevelopmentData(home)).toThrow();
    expect(() => withDataDirectory(home, () => {})).toThrow();
  });
  expect(resetDevelopmentData(home)).toBeUndefined();
});

test("a cancelled late result cannot create a transcript revision", async () => {
  const store = new Store(temporaryDirectory());
  const id = create(store,"会議");
  const rec = store.begin(id);
  const late = Promise.withResolvers<Utterance[]>();
  const media = new Media("unused");
  media.transcribe = () => late.promise;
  const app = new Meetings(store,media,()=>{});
  app.transcribe(id,rec);
  app.cancel(rec);
  late.resolve([{source:"mic",text:"late",startMs:0,endMs:1}]);
  await waitFor(() => app.state().job,undefined);
  expect(app.state().recordings[0]?.revisions).toEqual([]);
  store.close();
});

test("automatic interruption cuts off screenshots before drain and retains delayed captures", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = create(store,"会議");
  const rec = store.begin(id);
  store.started(rec,1000);
  const shot = (time:number) => store.addShot(id,new Uint8Array([1]),time);
  shot(1400);
  writeFileSync(join(root,rec,"capture.end"),"1300");
  shot(1500);
  expect(store.details(id).shots[0]?.recording).toBeNull();
  store.close();
  const reopened = new Store(root);
  reopened.addShot(id,new Uint8Array([1]),1200);
  expect(reopened.details(id).shots.map(s => s.recording)).toEqual([null,null,rec]);
  reopened.close();
});

test("memo edits and recovery preserve a legacy title beyond the new title limit", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const title = "長".repeat(121);
  const id = create(store,title);
  const { workspace, meeting } = store.details(id);
  store.edit({id,title,note:"編集"});
  expect(() => store.edit({id,title:title+"追記",note:"更新"})).toThrow();
  store.close();
  const reopened = new Store(root);
  reopened.recover(workspace,{...meeting!,note:"復元"});
  expect(reopened.details(id).meeting).toEqual({...meeting!,note:"復元"});
  reopened.close();
});

test("transcript pages are bounded, ordered and scoped to the meeting and revision", () => {
  const store = new Store(temporaryDirectory());
  const id = create(store,"長い会議");
  const rec = store.begin(id);
  const lines = Array.from({length:10000}, (_,i) => ({
    source:"mic" as const, startMs:i, endMs:i+1, text:String(i),
  }));
  store.save(rec,lines);
  const revision = store.details(id).recordings[0]!.revisions[0]!.id;
  const first = store.lines(id,revision);
  expect(first.lines).toEqual(lines.slice(0,100));
  expect(store.lines(create(store,"別会議"),revision,first.next).lines).toEqual([]);
  expect(() => store.lines(id,revision,{ordinal:-1,offset:0})).toThrow();
  const text = "会議🌸".repeat(3000);
  store.save(rec,[{source:null,startMs:null,endMs:null,text}]);
  const updated = store.details(id).recordings[0]!.revisions[0]!.id;
  expect(store.lines(id,revision,first.next).lines).toEqual(lines.slice(100,200));
  const last = store.lines(id,revision,{ordinal:9900,offset:0});
  expect(last.lines).toEqual(lines.slice(-100));
  expect(last.next).toBeUndefined();
  const a = store.lines(id,updated);
  const b = store.lines(id,updated,a.next);
  const c = store.lines(id,updated,b.next);
  expect(a.next).toEqual({ordinal:0,offset:4096});
  expect(c.next).toBeUndefined();
  expect([...a.lines,...b.lines,...c.lines].map(line=>line.text).join("")).toBe(text);
  store.close();
});

for (const phase of ["starting","recording","stopping"]) {
  test("quit waits for the helper and indexes delayed audio during " + phase, async () => {
    const root = temporaryDirectory();
    const store = new Store(root);
    const id = create(store,"会議");
    const media = new Media("unused");
    const start = Promise.withResolvers<void>();
    const drain = Promise.withResolvers<void>();
    let stops = 0, transcriptions = 0;
    media.record = async (dir, ready) => {
      await start.promise;
      ready(() => { stops++; });
      await drain.promise;
      writeFileSync(join(dir,"mic.start"),"0");
      writeFileSync(join(dir,"mic.caf"),"late audio");
    };
    media.transcribe = async () => { transcriptions++; return []; };
    const app = new Meetings(store,media,()=>{});
    app.record(id);
    if (phase !== "starting") {
      start.resolve();
      await waitFor(()=>app.state().job?.phase,"recording");
    }
    if (phase === "stopping") app.stop(app.state().job!.recording);
    const done = app.shutdown();
    expect(app.shutdown()).toBe(done);
    start.resolve();
    await waitFor(()=>stops,1);
    expect(done).toBeDefined();
    expect(app.state().job).toBeDefined();
    drain.resolve();
    await done;
    expect(app.shutdown()).toBeUndefined();
    expect(transcriptions).toBe(0);
    store.close();
    const reopened = new Store(root);
    expect(reopened.details(id).recordings[0]?.audio).toBeTrue();
    reopened.close();
  });
}

test("missing first or middle segments on recovery block incomplete revisions", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = create(store,"中断");
  for (const names of [["mic","mic-2","system"],["mic","system-1"]]) {
    const rec = store.begin(id);
    store.save(rec,[{source:"mic",startMs:0,endMs:10,text:"以前の版"}]);
    for (const name of names) {
      writeFileSync(join(root,rec,name+".caf"),"audio");
      writeFileSync(join(root,rec,name+".start"),"1");
    }
  }
  store.close();
  const recovered = new Store(root);
  const records = recovered.details(id).recordings;
  expect(records).toHaveLength(2);
  for (const rec of records) {
    expect(rec.audioProblem).toContain("一部");
    expect(() => recovered.directory(id,rec.id)).toThrow("一部");
    expect(() => recovered.save(rec.id,[])).toThrow("一部");
    expect(recovered.lines(id,rec.revisions[0]!.id).lines[0]?.text).toBe("以前の版");
  }
  recovered.close();
});

for (const acquired of [false,true]) {
  test("quit waits for screenshot cleanup, acquired=" + acquired, async () => {
    const root = temporaryDirectory();
    const store = new Store(root);
    const id = create(store,"撮影");
    const media = new Media("unused");
    const cleanup = Promise.withResolvers<void>();
    let aborted = false;
    media.screenshot = async signal => {
      signal.addEventListener("abort",()=>{ aborted = true; });
      await cleanup.promise;
      if (!acquired) signal.throwIfAborted();
      return {jpeg:new Uint8Array([1]),created:1};
    };
    const app = new Meetings(store,media,()=>{});
    const capture = app.capture(id).then(()=>true,()=>false);
    const pending = app.shutdown();
    expect(pending).toBeDefined();
    expect(aborted).toBeTrue();
    cleanup.resolve();
    await pending;
    expect(await capture).toBe(acquired);
    expect(app.shutdown()).toBeUndefined();
    store.close();
    const reopened = new Store(root);
    expect(reopened.details(id).shots).toHaveLength(acquired ? 1 : 0);
    reopened.close();
  });
}

test("the index and both files are evidence of expected trailing audio", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const id = create(store,"区間");
  const early = store.begin(id), late = store.begin(id);
  for (const rec of [early,late]) {
    writeFileSync(join(root,rec,"mic.caf"),"audio");
    writeFileSync(join(root,rec,"mic.start"),"0");
  }
  store.finish(late,"finished");
  for (const rec of [early,late]) writeFileSync(join(root,rec,"mic-1.start"),"300");
  store.close();
  const reopened = new Store(root);
  for (const rec of [early,late]) {
    expect(() => reopened.directory(id,rec)).toThrow("一部");
    expect(() => reopened.save(rec,[])).toThrow("一部");
  }
  rmSync(join(root,early,"mic-1.start"));
  expect(() => reopened.directory(id,early)).toThrow("一部");
  reopened.close();
});
