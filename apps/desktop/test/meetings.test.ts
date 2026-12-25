import { Calendar } from "../src/main/calendar";
import { expect, test } from "bun:test";
import { Meetings } from "../src/main/meetings";
import { Media } from "../src/platform/media";
import { storageBytes } from "../src/platform/storage-usage";
import { databaseName, Store } from "../src/storage/store";
import { createMeeting, temporaryDirectories } from "./fixtures/meetings";

const temporaryDirectory = temporaryDirectories();

test("only the active store holds the exclusive lock, even while closed queries remain referenced", () => {
  const root = temporaryDirectory();
  const first = new Store(root);
  const id = createMeeting(first,"再起動");
  expect(first.details(id).meeting?.title).toBe("再起動");
  expect(() => new Store(root)).toThrow(/locked/);
  first.close();
  const second = new Store(root);
  try {
    first.close();
    expect(second.details(id).meeting?.title).toBe("再起動");
    expect(() => new Store(root)).toThrow(/locked/);
  } finally { second.close(); }
});

test("dashboard measures nested recording files in the data folder",async()=>{
  const root = temporaryDirectory();
  const data = crypto.getRandomValues(new Uint8Array(65536));
  for (const path of [`${crypto.randomUUID()}/audio.caf`,databaseName,`${databaseName}-wal`,"Backups/one/db","agents/a/file","other/file"]) {
    await Bun.write(`${root}/${path}`,data);
  }
  const usage = await storageBytes(root,databaseName);
  for (const size of Object.values(usage)) expect(size).toBeGreaterThan(0);
  expect(usage.database).toBeGreaterThan(usage.recordings);
  const total = await Bun.$`/usr/bin/du -sk ${root}`.text();
  expect(Object.values(usage).reduce((sum,size)=>sum+size,0)).toBe(parseInt(total,10)*1024);
});

test("dashboard storage handles an empty data folder and rejects a missing one",async()=>{
  const root = temporaryDirectory();
  const usage = await storageBytes(root,databaseName);
  expect(usage).toEqual({recordings:0,database:0,backups:0,ai:0,other:usage.other});
  expect(usage.other).toBeGreaterThanOrEqual(0);
  await expect(storageBytes(`${root}/missing`,databaseName)).rejects.toThrow();
});

test("dashboard orders saved meetings and projects by edits, excluding trash and removed projects",()=>{
  const store = new Store(temporaryDirectory());
  const id = createMeeting(store,"first");
  for (let index=0;index<5;index++) createMeeting(store,String(index));
  expect(store.library.recents().meetings.map(item=>item.title)).toEqual(["4","3","2","1","0"]);
  store.edit({id,title:"first",note:"changed"});
  expect(store.library.recents().meetings[0]?.id).toBe(id);
  const project = store.library.project({name:"First",instructions:""});
  store.library.project({name:"Second",instructions:""});
  store.library.organize({id,projectId: project});
  expect(store.library.recents().projects[0]?.id).toBe(project);
  store.library.removeProject(project);
  store.library.organize({id,trashed:true});
  expect(store.library.recents().projects.map(item=>item.name)).toEqual(["Second"]);
  expect(store.library.recents().meetings[0]?.title).toBe("4");
  store.library.organize({id,trashed:false});
  store.documents.save({id,kind:"summary",base:null,body:"new"});
  expect(store.library.recents().meetings[0]?.id).toBe(id);
  store.close();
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
  expect(store.library.search({}).items).toEqual([]);
  const page = app.newDraft().meeting!;
  expect(page.id).not.toBe(empty.id);
  expect(() => app.edit({...page, title:"a".repeat(121)})).toThrow();
  expect(store.library.search({}).items).toEqual([]);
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
  expect(reopened.library.search({}).items).toEqual([
    {id:second.id, title:"次の会議", created:second.created},
    {id:page.id, title:"打ち合わせ", created:page.created},
  ]);
  reopened.close();
});

test("a pending capture cannot replace edits or the next draft", async () => {
  const store = new Store(temporaryDirectory());
  const media = new Media("unused");
  const pending = Promise.withResolvers<Uint8Array<ArrayBuffer>>();
  media.screenshot = async () => ({image:await pending.promise, created:Date.now()});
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
  expect(store.library.search({}).items).toHaveLength(1);
  store.close();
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
  expect(reopened.library.search({}).items).toHaveLength(1);
  expect(reopened.details().meeting).toEqual({...page,note:"更新"});
  reopened.close();
  const other = new Store(temporaryDirectory());
  expect(() => other.recover(workspace,page)).toThrow("保存先");
  expect(other.library.search({}).items).toHaveLength(0);
  other.close();
});

test("memo edits and recovery preserve a legacy title beyond the new title limit", () => {
  const root = temporaryDirectory();
  const store = new Store(root);
  const title = "長".repeat(121);
  const id = createMeeting(store,title);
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
  const id = createMeeting(store,"長い会議");
  const {recording:rec} = store.beginRecording(id);
  const lines = Array.from({length:10000}, (_,i) => ({
    source:"mic" as const, startMs:i, endMs:i+1, text:String(i),
  }));
  store.recordings.saveTranscript(rec,lines);
  const revision = store.details(id).recordings[0]!.revisions[0]!.id;
  const first = store.lines(id,revision);
  expect(store.locateLine(id," 9955 ")).toEqual({recording:rec,revision,ordinal:9955,offset:0});
  expect(()=>store.locateLine(id," ")).toThrow();
  expect(first.lines).toEqual(lines.slice(0,100));
  expect(store.lines(createMeeting(store,"別会議"),revision,first.next).lines).toEqual([]);
  expect(() => store.lines(id,revision,{ordinal:-1,offset:0})).toThrow();
  const text = "会議🌸".repeat(3000);
  store.recordings.saveTranscript(rec,[{source:null,startMs:null,endMs:null,text}]);
  const updated = store.details(id).recordings[0]!.revisions[0]!.id;
  expect(store.locateLine(id,"9955")).toBeNull();
  const {recording:another} = store.beginRecording(id);
  store.recordings.saveTranscript(another,[{source:"system",startMs:0,endMs:5,text:text+"TEST"}]);
  expect(store.locateLine(id,"test")).toMatchObject({recording:another,ordinal:0,offset:9000});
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

test("moving a meeting updates both recent projects and clearing updates the former one", () => {
  const store = new Store(temporaryDirectory());
  try {
    const {library} = store;
    const first = library.project({name:"First",instructions:""});
    const second = library.project({name:"Second",instructions:""});
    store.materialize({id:"meeting",title:"Review",created:1,note:"",initialProject:first});
    const recent = () => library.recents().projects.map(item => item.name);
    expect(recent()).toEqual(["First","Second"]);
    library.project({name:"Third",instructions:""});
    library.organize({id:"meeting",projectId:second});
    expect(recent()).toEqual(["Second","First","Third"]);
    library.project({name:"Fourth",instructions:""});
    library.organize({id:"meeting",projectId:null});
    expect(recent()[0]).toBe("Second");
    library.organize({id:"meeting",projectId:first});
    library.removeProject(first);
    expect(recent()).toEqual(["Second","Fourth","Third"]);
  } finally { store.close(); }
});

test.each([false,true])("reopening an occurrence during a capture preserves its identity, joined=%s", async joined=>{
  const store=new Store(temporaryDirectory());
  try {
    const media=new Media("unused");
    const pending=Promise.withResolvers<Uint8Array<ArrayBuffer>>();
    media.screenshot=async()=>({image:await pending.promise,created:Date.now()});
    const app=new Meetings(store,media,()=>{});
    const item={event:"weekly",start:1000,end:2000,title:"定例",series:"",participants:"",url:""};
    const page=app.newDraft(undefined,item).meeting!;
    const capture=app.capture(page.id);
    const next=app.newDraft(undefined,{...item,start:3000,end:4000}).meeting!;
    expect(next.id).not.toBe(page.id);
    if (joined) expect(store.library.link(item)).toBe(page.id);
    else expect(app.newDraft(undefined,{...item,title:"変更後"}).meeting).toMatchObject({id:page.id,title:"変更後"});
    pending.resolve(new Uint8Array([255,216,255,217]));
    await capture;
    app.edit({...page,note:"撮影後"});
    expect(store.library.linkedMeeting(item)).toBe(page.id);
    expect(app.state(page.id).meeting?.note).toBe("撮影後");
    expect(app.state(page.id).shots).toHaveLength(1);
    if (joined) expect(app.state(next.id).meeting).toEqual(next);
  } finally {store.close();}
});

const invitation={event:"weekly",start:1000,end:2000,title:"定例",series:"",participants:"A、B",url:""};

test.each(["定例","長".repeat(121)])("replaying a calendar edit restores its occurrence, participants and title %s",async title=>{
  const event={...invitation,title};
  const root=temporaryDirectory();
  const store=new Store(root);
  const app=new Meetings(store,new Media("unused"),()=>{});
  const {workspace,meeting}=app.newDraft(undefined,event);
  const page=JSON.parse(JSON.stringify({...meeting,note:"準備",only:"note"}));
  store.close();
  const reopened=new Store(root);
  try {
    await expect(reopened.recover(workspace,page,async()=>({...invitation,start:2000}))).rejects.toThrow();
    expect(reopened.details(page.id).meeting).toBeNull();
    const calendar=new Calendar(reopened,async range=>{
      expect(range!.from).toBeLessThan(invitation.start);
      expect(range!.to).toBeGreaterThan(invitation.start);
      return {entries:[event],missing:[]};
    },()=>{},()=>true);
    await reopened.recover(workspace,page,slot=>calendar.recoverOccurrence(slot));
    expect(reopened.library.linkedMeeting(invitation)).toBe(page.id);
    expect(reopened.details(page.id).metadata?.participants).toBe("A\nB");
    expect(reopened.details(page.id).meeting).toMatchObject({note:"準備",title});
  } finally {reopened.close();}
});

test("clearing the calendar title stays transient and survives the first memo",()=>{
  const store=new Store(temporaryDirectory());
  try {
    const app=new Meetings(store,new Media("unused"),()=>{});
    const page=app.newDraft(undefined,invitation).meeting!;
    app.edit({...page,title:"",only:"title"});
    expect(app.detail(page.id).meeting?.title).toBe("");
    expect(app.newDraft(undefined,invitation).meeting?.title).toBe("");
    expect(store.details(page.id).meeting).toBeNull();
    app.edit({...app.detail(page.id).meeting!,note:"準備",only:"note"});
    expect(store.details(page.id).meeting?.title).toBe("新しいミーティング");
    expect(store.library.linkedMeeting(invitation)).toBe(page.id);
  } finally {store.close();}
});

test("saving a calendar draft preserves its project, occurrence and participants together", () => {
  const store = new Store(temporaryDirectory());
  try {
    const app = new Meetings(store,new Media("unused"),()=>{});
    const projectId = store.library.project({name:"Planning",instructions:""});
    const page = app.newDraft(projectId,invitation).meeting!;
    app.edit({...page,note:"準備",only:"note"});
    expect(store.library.linkedMeeting(invitation)).toBe(page.id);
    expect(store.library.metadata(page.id)).toMatchObject({projectId,participants:"A\nB"});
  } finally { store.close(); }
});
