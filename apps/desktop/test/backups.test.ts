import { afterEach, beforeEach, expect, test } from "bun:test";
import { Database } from "bun:sqlite";
import { appendFileSync, existsSync, mkdtempSync, readdirSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { nativeHelper as helper } from "../native";
import { backupRequests } from "../src/main/backups";
import { DriveBackups } from "../src/platform/drive";
import { saveArchive } from "../src/platform/backup-archive";
import type { GoogleClient } from "../src/platform/google";
import { backupFixture } from "./fixtures/backup";
import { Store } from "../src/storage/store";
import { backupChanged, type RemoteBackups } from "../src/contract/backups";

let root:string;
beforeEach(()=>{root=mkdtempSync(join(tmpdir(),"dahlia-backup-"));});
afterEach(()=>rmSync(root,{recursive:true,force:true}));

function localServices(store:Store,directory:string,archive="",volume?:()=>RemoteBackups) {
  return backupRequests({root:directory,helper,volume,local:store.backups,google:async()=>{throw new Error("unexpected");},
    choose:async()=>archive,chooseDirectory:async()=>[root],show:()=>{},trash:()=>false,idle:()=>{}});
}

test.skipIf(!existsSync(helper))("a volume copy preserves the selected generation, verifies its ID, and keeps without importing",async()=>{
  const first=mkdtempSync(join(root,"source-"));
  const second=mkdtempSync(join(root,"destination-"));
  const original=new Store(first);
  const destination=new Store(second);
  try {
    const location=`volume:fixture.cloud.databricks.com:${crypto.randomUUID()}` as const;
    const archive=join(root,"remote.tar.gz");
    const uploaded:string[]=[];
    const volume=()=>({
      list:async()=>uploaded.map(id=>({id,name:`${id}.tar.gz`})),
      upload:async(id:string,path:string)=>{await Bun.write(archive,Bun.file(path));uploaded.push(id);},
      download:async(_id:string,path:string)=>{await Bun.write(path,Bun.file(archive));},
      remove:async()=>{throw new Error("unexpected");},
    });
    const source=localServices(original,first,"",volume);
    const copy=localServices(destination,second,"",volume);
    original.materialize({id:crypto.randomUUID(),title:"before",created:2,note:""});
    const id=await source.backup({});
    original.materialize({id:crypto.randomUUID(),title:"after",created:3,note:""});
    const canceled=source.uploadBackup({location,localId:id});
    source.cancelBackup({});
    await expect(canceled).rejects.toThrow();
    expect(uploaded).toEqual([]);
    await source.uploadBackup({location,localId:id});
    expect(await copy.remoteBackups({location})).toEqual([{id,name:`${id}.tar.gz`}]);
    await expect(copy.inspectBackup({remote:{location,id:`1730462400000-${crypto.randomUUID()}`}})).rejects.toThrow("検証");
    const preview=await copy.inspectBackup({remote:{location,id}});
    expect(preview).toMatchObject({id,count:1,canKeep:true});
    await copy.keepBackup(preview!);
    expect(await copy.backups({})).toEqual([id]);
    expect(destination.library.search({}).items).toHaveLength(0);
    expect(original.library.search({}).items).toHaveLength(2);
    expect(await source.backups({})).toEqual([id]);
    expect(readdirSync(join(second,"BackupTransfers"))).toEqual([]);
  } finally { original.close();destination.close(); }
});

test.skipIf(!existsSync(helper))("portable backups preserve a verified generation, without writing meetings until restore is confirmed",async()=>{
  const first=mkdtempSync(join(root,"first-"));
  const second=mkdtempSync(join(root,"second-"));
  const original=new Store(first);
  const destination=new Store(second);
  try {
    const id=crypto.randomUUID();
    original.materialize({id,title:"調査",created:2,note:"メモ"});
    original.library.project({name:"開発",instructions:""});
    original.documents.save({id,kind:"summary",base:null,body:"結果"});
    original.addShot(id,new Uint8Array([10,20]),1000);
    const api=localServices(original,first);
    const generation=await api.backup({});
    const archive=join(root,`${generation}.tar.gz`);
    const canceled=api.exportBackup({id:generation});
    api.cancelBackup({});
    await expect(canceled).rejects.toThrow();
    expect(existsSync(archive)).toBe(false);
    expect(await api.exportBackup({id:generation})).toBe(true);
    const bytes=await Bun.file(archive).bytes();
    await expect(api.exportBackup({id:generation})).rejects.toThrow("同名");
    expect(await Bun.file(archive).bytes()).toEqual(bytes);
    expect(readdirSync(root).filter(name=>name.startsWith(".dahlia-"))).toEqual([]);
    expect(readdirSync(join(first,"BackupTransfers"))).toEqual([]);
    const imported=localServices(destination,second,archive);
    const file=await imported.inspectBackup({});
    expect(file).toMatchObject({id:generation,count:1,projects:1,summaries:1,transcripts:0,images:1,canKeep:true});
    expect(file).not.toHaveProperty("identity");
    await imported.keepBackup(file!);
    expect(()=>imported.importBackup(file!)).toThrow();
    expect(await imported.backups({})).toEqual([generation]);
    expect(destination.library.search({}).items).toHaveLength(0);
    expect(readdirSync(join(second,"Backups",generation)).sort()).toEqual(["database.sqlite","manifest.json"]);
    const duplicate=await imported.inspectBackup({});
    expect(duplicate?.canKeep).toBe(false);
    expect(()=>imported.keepBackup(duplicate!)).toThrow();
    const mac=await imported.inspectBackup({localId:generation});
    expect(mac?.canKeep).toBe(false);
    expect(()=>imported.importBackup(duplicate!)).toThrow();
    expect(await imported.importBackup(mac!)).toBe(1);
    expect(destination.library.search({}).items[0]?.id).not.toBe(id);
    expect(readdirSync(join(second,"BackupTransfers"))).toEqual([]);
  } finally { original.close();destination.close(); }
});

test("local backup validation rejects damaged, substituted and unexpected contents before publication or restore",async()=>{
  const store=new Store(root);
  try {
    store.materialize({id:crypto.randomUUID(),title:"保護",created:1,note:""});
    const api=localServices(store,root);
    const id=await api.backup({});
    const local=join(root,"Backups",id);
    const preview=await api.inspectBackup({localId:id});
    const staging=join(root,"BackupTransfers",readdirSync(join(root,"BackupTransfers"))[0]!);
    async function modify(directory:string,statement:string) {
      const path=join(directory,"database.sqlite");
      const db=new Database(path);
      db.exec(statement);
      db.close();
      const manifest=join(directory,"manifest.json");
      const original=await Bun.file(manifest).json();
      const sha256=new Bun.CryptoHasher("sha256").update(await Bun.file(path).bytes()).digest("hex");
      await Bun.write(manifest,JSON.stringify({...original,sha256}));
    }
    await modify(staging,"UPDATE meetings SET title='差替'");
    await expect(api.importBackup(preview!)).rejects.toThrow("検証");
    expect(store.library.search({}).items).toHaveLength(1);
    await modify(local,"CREATE VIEW unexpected AS SELECT title FROM meetings");
    await expect(api.inspectBackup({localId:id})).rejects.toThrow("検証");
    await expect(api.exportBackup({id})).rejects.toThrow("検証");
    appendFileSync(join(local,"database.sqlite"),"changed");
    await expect(api.exportBackup({id})).rejects.toThrow("検証");
    await expect(api.exportBackup({id:"../"})).rejects.toThrow("見つかりません");
    expect(existsSync(join(root,`${id}.tar.gz`))).toBe(false);
    expect(readdirSync(join(root,"BackupTransfers"))).toEqual([]);
  } finally { store.close(); }
});

test("a yielded copy rejects intervening edits, releases the snapshot and never publishes staging files", async()=>{
  const store=new Store(root);
  try {
    const id=crypto.randomUUID();
    store.materialize({id,title:"初版",created:1,note:""});
    const pending=store.backups.create();
    store.materialize({id:crypto.randomUUID(),title:"追記",created:2,note:""});
    await expect(pending).rejects.toThrow(backupChanged);
    expect(readdirSync(join(root,"Backups"))).toEqual([]);
    for (let index=0;index<5;index++) store.addShot(id,new Uint8Array([index]),1000+index);
    for (let index=0;index<65;index++) store.materialize({id:crypto.randomUUID(),title:`定例 ${index}`,created:index,note:""});
    const generation=await store.backups.create();
    expect(await store.backups.restore(generation)).toBe(67);
    const copy=store.library.search({query:"初版"}).items.find(row=>row.id!==id)!;
    expect(store.details(copy.id).shots.map(shot=>store.imageBytes(copy.id,shot.id)[0]).sort()).toEqual([0,1,2,3,4]);
  } finally { store.close(); }
});

test("recording and cancellation preempt a local backup before publish or restore",async()=>{
  const store=new Store(root);
  let active=false;
  const api=backupRequests({root,helper,local:store.backups,google:async()=>{throw new Error("unexpected");},
    choose:async()=>undefined,chooseDirectory:async()=>[],show:()=>{},trash:()=>false,idle:()=>{if (active) throw new Error("recording");}});
  try {
    const id=crypto.randomUUID();
    store.materialize({id,title:"元の会議",created:1,note:""});
    const stopped=api.backup({});
    api.cancelBackup({});
    await expect(stopped).rejects.toThrow();
    const pending=api.backup({});
    active=true;
    const {recording}=store.beginRecording(id);
    store.live.append(recording,{source:"mic",startMs:0,endMs:100,text:"中止後も保存"});
    await expect(pending).rejects.toThrow("recording");
    expect(store.live.lines(recording,0,1)[0]?.text).toBe("中止後も保存");
    expect(readdirSync(join(root,"Backups"))).toEqual([]);
    store.recordings.finish(recording,"finished");
    active=false;
    const generation=await api.backup({});
    const preview=await api.inspectBackup({localId:generation});
    const restore=api.importBackup(preview!);
    active=true;
    await expect(restore).rejects.toThrow("recording");
    expect(store.library.search({}).items).toHaveLength(1);
  } finally { store.close(); }
});

test("archive streaming appends chunks, rejects empty, aborted or oversized transfers and won't overwrite",async()=>{
  const path=join(root,"archive");
  const controller=new AbortController();
  const stream=new ReadableStream({start(writer){
    for (const part of ["first","second","third"]) writer.enqueue(new TextEncoder().encode(part));
    writer.close();
  }});
  await saveArchive(new Response(stream),path,controller.signal);
  await expect(saveArchive(new Response("replace"),path,controller.signal)).rejects.toThrow();
  expect(await Bun.file(path).text()).toBe("firstsecondthird");
  await expect(saveArchive(new Response(""),path+"empty",controller.signal)).rejects.toThrow();
  await expect(saveArchive(new Response("x",{headers:{"Content-Length":"3300000000"}}),path+"large",controller.signal)).rejects.toThrow();
  controller.abort();
  await expect(saveArchive(new Response("cancelled"),path+"abort",controller.signal)).rejects.toThrow();
});

test("Drive scopes to unique folders, paginates and only trashes matching file IDs",async()=>{
  let duplicate=false,collision=false,deleted="";
  const request:GoogleClient["request"]=async(path,init)=>{
    if (init?.method==="PATCH") { deleted=path; return Response.json({}); }
    const params=new URL(path,"https://www.googleapis.com").searchParams;
    const query=params.get("q")!;
    if (query.includes("'root'")) return Response.json({files:duplicate?[{id:"a"},{id:"b"}]:[{id:"a"}]});
    if (query.includes("'a'")) return Response.json({files:[{id:"b"}]});
    expect(query).toContain("'b' in parents");
    if (collision) return Response.json({files:[{id:"existing"}]});
    expect(query).not.toContain("name contains");
    return Response.json(params.has("pageToken") ? {files:[{id:"archive",name:"data.tar.gz"}]} : {files:[{id:"unrelated",name:"x.txt"}],nextPageToken:"next"});
  };
  const drive=new DriveBackups({namespace:"test",request},new AbortController().signal);
  expect(await drive.list()).toEqual([{id:"archive",name:"data.tar.gz"}]);
  await expect(drive.remove("unrelated")).rejects.toThrow();
  expect(deleted).toBe("");
  await drive.remove("archive");
  expect(deleted).toBe("/drive/v3/files/archive");
  const path=join(root,"file");
  await Bun.write(path,"x");
  collision=true;
  await expect(drive.upload("abc",path)).rejects.toThrow("同名");
  duplicate=true;
  await expect(drive.list()).rejects.toThrow("複数");
});

test.skipIf(!existsSync(helper))("Drive and file restore use a verified single-use preview and isolated transfers",async()=>{
  const store=new Store(root);
  const path=join(root,"remote.tar.gz");
  const transfers=()=>readdirSync(join(root,"BackupTransfers"));
  let active=false;
  const request:GoogleClient["request"]=async(url,init)=>{
    if (init?.method==="POST") return new Response(null,{headers:{Location:"https://www.googleapis.com/upload/drive/v3/files?upload_id=sample"}});
    if (init?.method==="PUT") { await Bun.write(path,init.body as Blob); return Response.json({}); }
    if (url.endsWith("?alt=media")) return new Response(Bun.file(path));
    const query=new URL(url,"https://www.googleapis.com").searchParams.get("q")!;
    if (query.includes("mimeType =")) return Response.json({files:[{id:"folder"}]});
    return Response.json({files:existsSync(path)?[{id:"remote",name:"from-drive.tar.gz"}]:[]});
  };
  const api=backupRequests({root,helper,local:store.backups,google:async()=>({namespace:"test",request}),
    choose:async()=>path,chooseDirectory:async()=>[],show:()=>{},trash:()=>true,idle:()=>{if (active) throw new Error("recording");}});
  try {
    store.materialize({id:crypto.randomUUID(),title:"test",created:1,note:"notes"});
    await api.uploadBackup({location:"drive"});
    expect(transfers()).toEqual([]);
    expect(await api.backups({})).toEqual([]);
    const remote=await api.inspectBackup({remote:{location:"drive",id:"remote"}});
    expect(remote?.count).toBe(1);
    expect(transfers()).toHaveLength(1);
    api.cancelBackup({});
    expect(transfers()).toEqual([]);
    expect(()=>api.importBackup(remote!)).toThrow();
    const file=await api.inspectBackup({});
    expect(file?.id).toBe(remote?.id);
    expect(()=>api.importBackup(remote!)).toThrow();
    expect(await api.importBackup(file!)).toBe(1);
    expect(()=>api.importBackup(file!)).toThrow();
    const interrupted=await api.inspectBackup({});
    active=true;
    expect(()=>api.importBackup(interrupted!)).toThrow("recording");
    expect(transfers()).toEqual([]);
  } finally { store.close(); }
});

test("legacy assignment conflicts are visible before restore and cannot partially import", async () => {
  const store = new Store(root);
  try {
    const api = localServices(store,root);
    const projectId = store.library.project({name:"First",instructions:""});
    const second = store.library.project({name:"Second",instructions:""});
    store.materialize({id:"meeting",title:"Review",note:"",created:1,initialProject:projectId});
    const localId = await api.backup({});
    const snapshot = backupFixture(root,localId);
    await snapshot.downgrade(11);
    expect(await api.inspectBackup({localId})).toMatchObject({projectConflict:false});
    await snapshot.rewrite(`INSERT INTO meeting_projects VALUES ('meeting','${second}')`);
    const preview = await api.inspectBackup({localId});
    expect(preview).toMatchObject({projectConflict:true,count:1,projects:2});
    await expect(api.importBackup(preview!)).rejects.toThrow("旧バージョン");
    expect(store.library.projects()).toHaveLength(2);
    expect(store.library.recents().meetings).toHaveLength(1);
  } finally { store.close(); }
});

test("restore rejects a numeric string from an untyped backup before SQLite can coerce it", async () => {
  const store=new Store(root);
  try {
    store.materialize({id:"a",title:"First",created:1,note:""});
    store.materialize({id:"b",title:"Second",created:2,note:""});
    const id=await store.backups.create();
    await backupFixture(root,id).rewrite(`
      ALTER TABLE meetings RENAME TO original;
      CREATE TABLE meetings(id,title,created,note,project_id);
      INSERT INTO meetings SELECT id,title,CASE WHEN id='b' THEN '2' ELSE created END,note,project_id FROM original ORDER BY id;
      DROP TABLE original`);
    await expect(store.backups.restore(id)).rejects.toThrow("バックアップを検証");
    expect(store.library.recents().meetings).toHaveLength(2);
  } finally { store.close(); }
});

test.each([
  "UPDATE projects SET name=NULL",
  "INSERT INTO recordings(id,meeting,created,status,source) VALUES ('r','m',1,NULL,'both')",
  "INSERT INTO recordings(id,meeting,created,status,source) VALUES ('r','m',1,'invalid','both')",
])("restore checks raw values before rewriting names or statuses and rolls back earlier rows: %s", async statement => {
  const store=new Store(root);
  try {
    const project=store.library.project({name:"Original",instructions:""});
    store.materialize({id:"m",title:"Original",created:1,note:"",initialProject:project});
    const id=await store.backups.create();
    await backupFixture(root,id).rewrite(statement);
    await expect(store.backups.restore(id)).rejects.toThrow("バックアップを検証");
    expect(store.library.projects().map(row=>row.id)).toEqual([project]);
    expect(store.library.recents().meetings.map(row=>row.id)).toEqual(["m"]);
  } finally { store.close(); }
});
