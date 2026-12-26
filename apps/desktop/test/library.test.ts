import { expect, test } from "bun:test";
import { appendFileSync } from "node:fs";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { exportText } from "../src/main/library";
import { exampleCanvas, canvasSource } from "../src/contract/canvas";
import { DocumentCore } from "../lib/documents/core";
import { savedAudio } from "./fixtures/meetings";
import { LibraryFixture } from "./fixtures/library";

test("interactive scans yield to recording work and paginate equal dates by matched row", async () => {
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const hits = [];
  for (let index = 0; index < 215; index++) {
    const key = crypto.randomUUID();
    const note = index % 2 ? "検索対象" : "";
    if (note) hits.unshift(key);
    store.materialize({id:key, title:"会議", created:3000, note});
  }
  const {recording} = store.beginRecording(id);
  const writing = setTimeout(() => {
    store.live.append(recording,{source:"mic",text:"記録",startMs:1,endMs:2});
    store.recordings.stopped(recording, Date.now());
  }, 0);
  const first = await store.library.searchInteractive({query:"検索対象"});
  clearTimeout(writing);
  expect(store.live.page(recording).lines.map(line=>line.text)).toEqual(["記録"]);
  expect(first.more).toBeTrue();
  const second = await store.library.searchInteractive({query:"検索対象",offset:first.items.length});
  expect(second.more).toBeFalse();
  expect([...first.items,...second.items].map(row=>row.id)).toEqual(hits);
});

test("search includes every tied row across batches and excludes the upper timestamp", async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const rows = Array.from({length: 65}, (_,i) => ({id:String(i), title:"議題", created:3000 + i%4, note:""}));
  for (const row of rows) store.materialize(row);
  const expected = rows.reverse().filter(r => r.created < 3003 && r.created >= 3001)
    .sort((a,b) => b.created-a.created).map(r => r.id);
  const filter = {query:"議題", from:3001, until:3003};
  expect((await store.library.searchInteractive(filter)).items.map(r=>r.id)).toEqual(expected);
  expect(store.library.search({...filter,offset:16},"published",{simple:true}).items.map(r=>r.id)).toEqual(expected.slice(16));
});

test("notes preserve the checkpoint, search only projected text and reject divergent writes",async()=>{
  using fixture = new LibraryFixture();
  let {store, id} = fixture;
  const core = new DocumentCore();
  const note = "**原文**\n\n予算案";
  core.insertText(note,()=>crypto.randomUUID());
  const checkpoint = core.checkpoint();
  core.destroy();
  const edit = {id,title:"朝会",note,checkpoint};
  store.edit(edit);
  expect(()=>store.edit({...edit,note:"別の内容"})).toThrow("本文");
  expect(()=>store.edit({...edit,note:"別の内容",checkpoint:undefined})).toThrow("書式");
  expect(store.library.search({query:"予算案"},"published").items).toHaveLength(0);
  await store.backups.restore(await store.backups.create());
  store = fixture.reopen();
  const matches = store.library.search({query:"予算案"}).items;
  expect(matches).toHaveLength(2);
  for (const match of matches) expect(store.details(match.id).meeting).toMatchObject({note,checkpoint});
});

test("trashed pending audio keeps meeting data in backups without blocking other meetings",async()=>{
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  savedAudio(store,id);
  await expect(store.backups.create()).rejects.toThrow("未処理");
  store.library.organize({id,trashed:true});
  const generation=await store.backups.create();
  store.library.organize({id,trashed:false});
  await expect(store.backups.create()).rejects.toThrow("未処理");
  await store.backups.restore(generation);
  const restored=store.library.search({trash:true}).items[0]!;
  expect(restored.id).not.toBe(id);
  expect(store.details(restored.id).meeting!.title).toBe(store.details(id).meeting!.title);
  expect(store.details(restored.id).recordings).toHaveLength(0);
  expect(store.details(id).recordings[0]?.audio).toBeTrue();
});

test("local snapshot restores documents and references as copies, without audio, credentials or threads",async()=>{
  using fixture = new LibraryFixture();
  const {store, id, root} = fixture;
  const {recording} = store.beginRecording(id);
  await expect(store.backups.create()).rejects.toThrow("未処理");
  store.recordings.saveTranscript(recording,[{source:"mic",startMs:0,endMs:15,text:"朝です"}]);
  store.recordings.finish(recording,"finished");
  const shot=store.addShot(id,new Uint8Array([1,2]),2000);
  store.editImage(id,shot,0,{left:0,right:0.5,top:0,bottom:1},new Uint8Array([3]),"切抜");
  const project = store.library.project({name:"経理",instructions:""});
  store.library.organize({id,projectId: project,favorite:true});
  const key = {id,kind:"summary" as const};
  const {current} = store.documents.save({...key,base:null,body:"初版"});
  store.documents.save({...key,base:current,body:"次版"});
  const generation = await store.backups.create();
  expect(store.backups.list()).toEqual([generation]);
  const path = join(root,"Backups",generation,"database.sqlite");
  const db = new Database(path,{readonly:true});
  expect(db.query("SELECT name FROM sqlite_master WHERE name IN ('threads','messages','preferences','audio_segments','agents','tasks')").all()).toEqual([]);
  db.close();
  expect(await store.backups.restore(generation)).toBe(2);
  const restored = store.library.search({favorite:true}).items.find(item=>item.id!==id)!.id;
  expect(store.details(restored).metadata?.projectId).not.toBe(project);
  expect(store.details(restored).shots.length).toBe(1);
  const copy=store.details(restored).shots[0]!;
  expect([...store.imageBytes(restored,copy.id)]).toEqual([3]);
  expect([...store.imageBytes(restored,copy.id,true)]).toEqual([1,2]);
  expect(store.imageText(restored,copy.id)).toBe("切抜");
  expect(store.documents.read({...key,id:restored}).history).toHaveLength(2);
  expect(store.documents.read({...key,id:restored}).body).toBe("次版");
  expect(store.documents.transcript(restored)[0]!.text).toBe("朝です");
  appendFileSync(path,"corrupt");
  await expect(store.backups.restore(generation)).rejects.toThrow("検証");
  expect(store.library.search({}).items).toHaveLength(4);
});

test("Canvas accepts fenced definitions and rejects unrelated JSON",()=>{
  expect(JSON.parse(canvasSource("```json\n"+JSON.stringify(exampleCanvas)+"\n```"))).toEqual(exampleCanvas);
  expect(()=>canvasSource('{"nodes":[]}')).toThrow();
});

test("flat project membership, filters and trash survive reopening without deleting meetings", () => {
  using fixture = new LibraryFixture();
  let {store, id, other} = fixture;
  const library = store.library;
  const projects = ["開発", "営業"].map(name => library.project({name,instructions:""}));
  library.organize({id, projectId:projects[1], favorite:true, participants:"佐藤"});
  expect(() => library.organize({id, projectId: "missing",favorite:false})).toThrow();
  expect(library.search({query:"佐藤", project:projects[1],favorite:true}).items[0]).toMatchObject({id,matched:"participants"});
  expect(library.search({query:"佐藤"},"published").items).toEqual([]);
  expect(library.search({query:"予算", from:1001}).items).toEqual([]);
  library.organize({id,trashed:true});
  library.removeProject(projects[0]!);
  store = fixture.reopen();
  expect(store.library.search({}).items.map(item => item.id)).toEqual([other]);
  expect(store.library.search({trash:true}).items[0]?.id).toBe(id);
  store.library.organize({id,trashed:false});
  expect(store.details(id).metadata?.projectId).toBe(projects[1]);
});

test("versioned Markdown rejects stale edits and other documents; restore is non-destructive", () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const key = {id,kind:"summary"} as const;
  const {documents, library} = store;
  const first = documents.save({...key,base:null,body:"# 決定"});
  expect(library.search({query:"決定"}).items[0]?.matched).toBe("summary");
  expect(library.search({query:"決定"},"published").items[0]).not.toHaveProperty("matched");
  const second = documents.save({...key,base:first.current,body:"# 見送り"});
  expect(library.search({query:"決定"}).items).toEqual([]);
  expect(() => documents.save({...key,base:first.current,body:"上書き"})).toThrow();
  expect(() => documents.read({...key,id:other,revision:first.current!})).toThrow();
  expect(() => documents.read({...key,kind:"canvas",revision:first.current!})).toThrow();
  const original = documents.read({...key,revision:first.current!});
  expect(documents.save({...key,base:second.current,body:original.body}).history).toHaveLength(3);
  expect(exportText(store,{id,format:"markdown"})).toContain("# 決定");
});

test("making a summary current moves its source and search without duplicating a version or reviving stale writers", () => {
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const {documents,library}=store;
  const key={id,kind:"summary"} as const;
  const source={provider:"test",model:"actual",detail:"brief" as const,language:"ja",revisions:[],
    requested:{provider:"test",model:"requested"},images:{total:3,described:1,failed:1,timedOut:1}};
  const first=documents.save({...key,base:null,body:"採択された提案"},"actual",source);
  const second=documents.save({...key,base:first.current,body:"保留された案件"});
  const foreign=documents.save({...key,id:other,base:null,body:"別の要約"});
  const canvas={id,kind:"canvas"} as const;
  const diagram=documents.save({...canvas,base:null,body:JSON.stringify(exampleCanvas)});
  const promote={...key,base:second.current,body:first.body,restoreFrom:first.currentVersion};
  for (const restoreFrom of [second.currentVersion,foreign.currentVersion,diagram.currentVersion,null]) {
    expect(()=>documents.save({...promote,restoreFrom:restoreFrom as string})).toThrow("復元元");
  }
  expect(()=>documents.save({...promote,body:"差し替え"})).toThrow("本文");
  expect(documents.read({...key,revision:first.currentVersion}).source).toEqual(source);
  expect(library.search({query:"採択"}).items).toHaveLength(0);
  expect(exportText(store,{id,format:"markdown"})).toContain(second.body);
  const current=documents.save(promote);
  expect(current).toMatchObject({body:first.body,source,currentVersion:first.currentVersion,history:second.history});
  expect(current.current).not.toBe(first.current);
  expect(documents.read({...key,revision:current.current!})).toEqual(current);
  expect(library.search({query:"採択"}).items[0]?.id).toBe(id);
  expect(library.search({query:"保留"}).items).toHaveLength(0);
  expect(exportText(store,{id,format:"markdown"})).toContain(first.body);
  expect(()=>documents.save({...key,base:first.current,body:"遅れた編集"})).toThrow("新しい版");
  expect(()=>documents.save(promote)).toThrow("新しい版");
  expect(documents.save({...key,base:current.current,body:first.body},"again",{...source,model:"again"})).toEqual(current);
  const reopened=fixture.reopen().documents;
  expect(reopened.read(key)).toEqual(current);
  expect(reopened.read({...key,revision:second.currentVersion}).body).toBe(second.body);
  expect(reopened.save({...key,base:current.current,body:"次の編集"}).history).toHaveLength(3);
  const next=reopened.save({...canvas,base:diagram.current,body:JSON.stringify({...exampleCanvas,name:"Revised"})});
  const restored=reopened.save({...canvas,base:next.current,body:diagram.body,restoreFrom:diagram.currentVersion});
  expect(restored.history).toHaveLength(3);
  expect(restored.currentVersion).not.toBe(diagram.currentVersion);
});

test("a saved correction fits one editable page measured in SQLite characters", () => {
  using fixture = new LibraryFixture();
  const {store,id} = fixture;
  const {recording} = store.beginRecording(id);
  store.recordings.saveTranscript(recording,[{source:"mic",startMs:0,endMs:10,text:"original"}]);
  const current = () => store.details(id).recordings[0]!.revisions[0]!.id;
  const edit = {id,recording,revision:current(),ordinal:0};
  const text = "🌸".repeat(4096);
  expect(() => store.documents.correct({...edit,text:text+"a"})).toThrow();
  expect(() => store.documents.correct({...edit,text:"before\0after"})).toThrow();
  store.documents.correct({...edit,text});
  const page = store.lines(id,current());
  expect(page.next).toBeUndefined();
  expect(page.lines[0]!.text).toBe(text);
});

test("correction, selection, search and export follow the actual current transcript", () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const {recording} = store.beginRecording(id);
  store.recordings.saveTranscript(recording,[{source:"mic",startMs:125,endMs:2000,text:"決定"}]);
  const revision = store.details(id).recordings[0]!.revisions[0]!.id;
  const edit = {id,recording,revision,ordinal:0,text:"保留"};
  const {documents} = store;
  expect(() => documents.correct({...edit,id:other})).toThrow();
  expect(() => documents.restore({...edit,recording:store.beginRecording(other).recording,id:other})).toThrow();
  documents.correct(edit);
  expect(() => documents.correct(edit)).toThrow();
  expect(exportText(store,{id,format:"srt"})).toBe("1\n00:00:00,125 --> 00:00:02,000\n保留\n");
  expect(store.library.search({query:"決定"}).items).toEqual([]);
  documents.restore(edit);
  expect(store.details(id).recordings[0]!.revisions.map(item => item.number)).toEqual([1,2]);
  expect(store.library.search({query:"決定"}).items[0]).toMatchObject({id,matched:"transcript"});
});
