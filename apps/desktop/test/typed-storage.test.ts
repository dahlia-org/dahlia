import { Database } from "bun:sqlite";
import { expect, test } from "bun:test";
import { queryMeetings } from "../src/main/meeting-tools";
import type { LiveTranscript } from "../src/storage/live-transcript";
import type { Store } from "../src/storage/store";
import type { InputId, MeetingId, RecordingId, ThreadId } from "../src/contract/ids";
import { conversationPage, sessionContext } from "../src/storage/conversation-log";
import { meetingShots } from "../src/storage/image-analysis";
import { migrate } from "../src/storage/schema";
import { meetingFields } from "../src/storage/search-sources";
import { readLabels } from "../src/storage/meeting-labels";
import { LibraryFixture } from "./fixtures/library";
import { savedAudio } from "./fixtures/meetings";
import { Documents } from "../src/storage/documents";
import { ImageJobs, checkedImageDestination } from "../src/storage/image-jobs";

type Reject<T extends false> = T;
type LatestShot = LiveTranscript["latestShot"];
type IdChecks = [
  Reject<[MeetingId] extends Parameters<LatestShot> ? true : false>,
  Reject<[number] extends Parameters<LatestShot> ? true : false>,
  Reject<[] extends Parameters<LatestShot> ? true : false>,
  Reject<string extends ReturnType<LatestShot> ? true : false>,
  Reject<InputId<"meeting"> extends Parameters<Store["recordings"]["audioDirectory"]>[1] ? true : false>,
  Reject<InputId<"recording"> extends Parameters<Store["details"]>[0] ? true : false>,
  Reject<InputId<"meeting"> extends Parameters<Store["assistant"]["requireChat"]>[0]["thread"] ? true : false>,
  Reject<RecordingId extends Parameters<Store["beginRecording"]>[0] ? true : false>,
  Reject<MeetingId extends Parameters<Store["recordings"]["started"]>[0] ? true : false>,
  Reject<ThreadId extends Parameters<Store["recordings"]["forMeeting"]>[0] ? true : false>,
  Reject<RecordingId extends Parameters<typeof sessionContext>[1] ? true : false>,
  Reject<string extends Parameters<Store["recordings"]["forMeeting"]>[0] ? true : false>,
  Reject<"invalid" extends Parameters<Store["beginRecording"]>[2] ? true : false>,
];

test("recordings and chats only belong to their original meeting", () => {
  using fixture = new LibraryFixture();
  const {id,other,store} = fixture;
  const first = savedAudio(store,id);
  const second = savedAudio(store,id);
  expect(store.details(id).recordings.map(row=>row.id)).toEqual([first,second]);
  expect(() => store.recordings.audioDirectory(other,first)).toThrow("録音が見つかりません");
  const thread = store.assistant.append({id},undefined,"user","hello");
  store.assistant.requireChat({id,thread});
  expect(() => store.assistant.requireChat({id:other,thread})).toThrow("会話が見つかりません");
  expect(() => store.assistant.requireChat({id:"",scope:"personal",thread})).toThrow("会話が見つかりません");
});

function library() {
  const db = new Database(":memory:");
  migrate(db);
  db.exec("INSERT INTO meetings(id,workspace,title,created) SELECT 'm',id,'Title',10 FROM workspaces");
  return db;
}

test.each(["{", "null", '{"summary":42,"before":20,"after":1}', '{"summary":"bad","before":1,"after":2}'])(
  "an invalid recap %s does not cut off history or cross a reset", raw => {
    using db = library();
    db.exec(`INSERT INTO threads(id,workspace,title,updated) SELECT 't',id,'thread',10 FROM workspaces;
      INSERT INTO messages(thread,role,body,created,fresh_session) VALUES
        ('t','user','before reset',1,0),('t','user','question',2,1),('t','assistant','answer',3,0)`);
    db.run("UPDATE messages SET compaction=? WHERE role='assistant'",[raw]);
    const page = conversationPage(db,"t",4);
    expect(page.messages.at(-1)?.compaction).toBeUndefined();
    const context = sessionContext(db,"t",4);
    expect(context.recap).toBeUndefined();
    expect(context.history.map(row=>row.body)).toEqual(["question","answer"]);
  });

test.each(['[42]', '["untrusted",42]', '{'])("search skips corrupt tags %s but preserves other matches", async raw => {
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const db=store["db"];
  db.run("INSERT INTO meeting_labels VALUES (?,'',?,'rev')",[other,raw]);
  db.run("INSERT INTO meeting_labels VALUES (?,'',?,'rev')",[id,JSON.stringify(["approved"])]);
  expect(()=>readLabels(db,other)).toThrow();
  const {library}=store;
  for (const simple of [true,false]) {
    expect(library.search({query:"朝会"},"all",{simple}).items.map(item=>item.id)).toEqual([id]);
    expect(library.search({query:"approved"},"all",{simple}).items.map(item=>item.id)).toEqual([id]);
    expect(library.search({query:"untrusted"},"all",{simple}).items).toEqual([]);
  }
  expect(library.search({tags:["approved"]}).items.map(item=>item.id)).toEqual([id]);
  expect((await library.searchTags({query:""})).items).toEqual(["approved"]);
  const page=await queryMeetings(store,{simple:true,query:"会"},new AbortController().signal);
  expect(JSON.parse(page.content[0]!.text).meetings).toMatchObject([{id:other,tags:[]},{id,tags:["approved"]}]);
});

test("stored crops must be a valid unit rectangle", () => {
  using db = library();
  db.exec(`INSERT INTO screenshots(id,meeting,created,jpeg) VALUES ('s','m',10,x'1234');
    INSERT INTO shot_edits VALUES ('s',1,'{"left":0.9,"top":0,"right":0.1,"bottom":1}',x'1234','')`);
  expect(() => meetingShots(db,"m")).toThrow("切り抜き");
});

test("invalid crop writes leave the original image and version usable", () => {
  using fixture = new LibraryFixture();
  const {id,store} = fixture;
  const original = new Uint8Array([1,2]);
  const shot = store.addShot(id,original,10);
  const crop = {left:0,top:0,right:1.1,bottom:1};
  expect(()=>store.editImage(id,shot,0,crop,new Uint8Array([3]),"")).toThrow("切り抜き");
  expect(store.shots(id)[0]).toMatchObject({version:0,crop:null});
  expect(store.imageBytes(id,shot)).toEqual(original);
});


test("attendee search skips malformed lists without falling back to participants",()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const db=store["db"];
  const invite={email:"guest@example.com"};
  const sql="INSERT INTO calendar_links VALUES (?,?,'',1,2,'','','guest',?)";
  db.run(sql,[id,id,JSON.stringify([invite])]);
  db.run(sql,[other,other,JSON.stringify([invite,42])]);
  const find=()=>store.library.search({},"published",{attendee:"guest"}).items.map(item=>item.id);
  expect(find()).toEqual([id]);
  db.run("UPDATE calendar_links SET attendees=NULL WHERE meeting=?",[other]);
  expect(find()).toEqual([other,id]);
});

test("Canvas JSON is checked before display and indexing",()=>{
  using db=library();
  const workspace=db.query<{id:string},[]>("SELECT id FROM workspaces").get()!.id;
  db.exec(`INSERT INTO document_versions VALUES ('v','m','canvas','{}',10,'edit');
    INSERT INTO documents(meeting,kind,current) VALUES ('m','canvas','v')`);
  expect(()=>new Documents(db,workspace).read({id:"m",kind:"canvas"})).toThrow("canvas/v1");
  expect(()=>meetingFields(db,"m",false)).toThrow("canvas/v1");
});

test("stored image jobs validate both model choices",()=>{
  const primary={provider:"p",model:"m"};
  const valid=JSON.stringify(["connection",{primary},"ja"]);
  expect(checkedImageDestination(valid)).toBe(valid);
  for (const plan of [{primary,fallback:{}},{primary:null},{primary:{...primary,thinking:1}}]) {
    expect(()=>checkedImageDestination(JSON.stringify(["connection",plan,"ja"]))).toThrow();
  }
});


test("a corrupt destination preserves local OCR and never queues a model request",()=>{
  using db=library();
  const workspace=db.query<{id:string},[]>("SELECT id FROM workspaces").get()!.id;
  const jobs=new ImageJobs(db,workspace);
  db.exec(`INSERT INTO screenshots(id,meeting,created,jpeg) VALUES ('s','m',10,x'0102');
    INSERT INTO image_jobs(shot,token,stage,status,destination) VALUES ('s','job','device','queued','{}')`);
  const local=jobs.claim("device")!;
  expect(local.destination).toBeNull();
  jobs.recognized(local,"saved");
  expect(jobs.claim("model")).toBeNull();
  expect(db.query("SELECT recognized_text FROM shot_edits WHERE shot='s'").get()).toEqual({recognized_text:"saved"});
});
