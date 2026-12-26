import { expect, spyOn, test } from "bun:test";
import { Database } from "bun:sqlite";
import { join } from "node:path";
import { localMCP } from "../src/main/local-mcp";
import { meetingSearch } from "../src/main/meeting-tools";
import { databaseName } from "../src/storage/store";
import { LibraryFixture } from "./fixtures/library";

function populate({store}: LibraryFixture) {
  for (let index=0; index<48; index++) {
    store.materialize({id:crypto.randomUUID(),title:`定例 ${index}`,note:"予算",created:index});
  }
  store.preferences.save({...store.preferences.read(),mcp:"read"});
}

const search = JSON.stringify({jsonrpc:"2.0",id:1,method:"tools/call",params:{name:"query_meetings",arguments:{query:"朝会"}}});
const cancel = JSON.stringify({jsonrpc:"2.0",method:"notifications/cancelled",params:{requestId:1}});
const connect = (controller=new AbortController()) => ({signal:controller.signal,send:()=>{}});

test("published pages preserve rank and reject meetings outside the current visible set", () => {
  using fixture = new LibraryFixture();
  const {id, other, root} = fixture;
  fixture.store.close();
  {
    using db = new Database(join(root,databaseName));
    db.exec(`INSERT INTO workspaces VALUES ('second',0);
      INSERT INTO meetings(id,workspace,title,created) VALUES ('private','second','非公開',0)`);
  }
  const store = fixture.reopen();
  const {published,library,feed} = store;
  const tools = meetingSearch(store,new AbortController().signal);
  library.organize({id,labels:{expected:null,description:"計画",tags:["予算"]}});
  expect(published.meetings([other,id])).toMatchObject([
    {id:other,description:"",tags:[]}, {id,description:"計画",tags:["予算"]},
  ]);
  expect(published.requireVisibleMeeting(other)).toBe(other);
  library.organize({id:other,trashed:true});
  for (const hidden of [other,"private","missing"]) {
    expect(() => published.requireVisibleMeeting(hidden)).toThrow("Unavailable meeting");
    expect(() => published.meetings([id,hidden])).toThrow("Unavailable meeting");
    expect(published.findMeeting(hidden)).toBeUndefined();
    expect(feed.snapshot(hidden)).toBeUndefined();
    expect(() => tools.execute("get_meeting_transcript",{meeting_id:hidden,revision:"r"})).toThrow("Unavailable meeting");
  }
});

test("literal meeting search skips the dictionary and matches metadata without summary bodies", async () => {
  using fixture = new LibraryFixture();
  const {store, id, other} = fixture;
  const project = store.library.project({name:"Team", instructions:"Private"});
  store.library.project({name:"Internal", instructions:""});
  store.library.organize({id, projectId:project, participants:"Only participant"});
  store.library.link({event:"event", series:"weekly", title:"50%_ Off weekly", start:1, end:2, participants:"Guest", url:""}, id);
  store.materialize({id:"another", title:"50%_ OFF", created:3000, note:""});
  store.materialize({id:"loose", title:"50 extra Off", created:4000, note:""});
  store.documents.save({id:other, kind:"summary", base:null, body:"50%_ Off"});
  const tools = meetingSearch(store, new AbortController().signal);
  const search = async (args: object) => JSON.parse(await tools.execute("query_meetings", {simple:true, query:" 50%_ off ", ...args}));
  using dictionary = spyOn(store.searchIndex, "query").mockRejectedValue(new Error("No dictionary"));
  const first = await search({limit:1});
  expect(first).toMatchObject({workspace:{id:store.workspace, name:"Personal"}, search_scope:"device_metadata", meetings:[{id:"another"}]});
  const next = await search({cursor:first.next_cursor});
  expect(next.meetings.map((row: {id:string}) => row.id)).toEqual([id]);
  expect(next.next_cursor).toBeNull();
  expect((await search({project:"teAM", project_id:project, attendee:"guest"})).meetings).toMatchObject([{id}]);
  expect((await search({project:"internal", project_id:project})).meetings).toEqual([]);
  for (const query of ["予算", "Only participant", "Guest", "50 Off", "50%_  off"]) expect((await search({query})).meetings).toEqual([]);
  await expect(search({cursor:first.next_cursor, simple:false})).rejects.toThrow("Invalid cursor");
  store.library.organize({id, trashed:true});
  await expect(search({cursor:first.next_cursor})).rejects.toThrow("Invalid cursor");
  expect((await search({})).meetings.map((row: {id:string}) => row.id)).toEqual(["another"]);
  expect(dictionary).not.toHaveBeenCalled();
});

test("meeting search defaults to 25 rows and describes only an active text search", async () => {
  using fixture = new LibraryFixture();
  populate(fixture);
  const tools = meetingSearch(fixture.store, new AbortController().signal);
  const recent = JSON.parse(await tools.execute("query_meetings", {}));
  expect(recent.meetings).toHaveLength(25);
  expect(recent.search_scope).toBeUndefined();
  const last = JSON.parse(await tools.execute("query_meetings", {cursor:recent.next_cursor}));
  expect(last.meetings).toHaveLength(25);
  expect(last.next_cursor).toBeNull();
  const result = JSON.parse(await tools.execute("query_meetings", {query:"朝会"}));
  expect(result.search_scope).toBe("device_metadata_and_retained_text_including_tags_calendar");
});

test("published search excludes private matches and releases the database for live speech before completing",async()=>{
  using fixture=new LibraryFixture();
  populate(fixture);
  const {store,id}=fixture;
  const {recording}=store.beginRecording(id);
  const tools=meetingSearch(store,new AbortController().signal);
  const pending=tools.execute("query_meetings",{query:"予算"});
  const speech={source:"mic" as const,startMs:0,endMs:100,text:"予算"};
  store.live.append(recording,speech);
  expect(store.live.lines(recording,0,1)[0]?.text).toBe("予算");
  store.recordings.finish(recording,"finished");
  store.recordings.saveTranscript(recording,[speech]);
  expect(JSON.parse(await pending).meetings).toHaveLength(0);
  expect(JSON.parse(await tools.execute("query_meetings",{query:"予算"})).meetings).toHaveLength(0);
  expect((await store.library.searchInteractive({query:"予算"})).items.length).toBe(49);
  expect(JSON.parse(await tools.execute("query_meetings",{query:"朝会"})).meetings[0].transcript_segment_count).toBe(1);
});

test("agent search stops on cancellation or changed access and rechecks an early match before publishing",async()=>{
  using fixture=new LibraryFixture();
  populate(fixture);
  const {store,id}=fixture;
  const controller=new AbortController();
  let allowed=true;
  const tools=meetingSearch(store,controller.signal,{current:()=>allowed});
  const query=()=>tools.execute("query_meetings",{query:"朝会"});
  const hidden=query();
  store.library.organize({id,trashed:true});
  await expect(hidden).rejects.toThrow("Unavailable");
  store.library.organize({id,trashed:false});
  const revoked=query();
  allowed=false;
  await expect(revoked).rejects.toThrow("permission");
  expect(query).toThrow();
  allowed=true;
  const interrupted=query();
  controller.abort();
  await expect(interrupted).rejects.toThrow();
  expect(query).toThrow();
});

test("MCP cancels only the matching connection and request, and releases IDs even before the scan unwinds",async()=>{
  using fixture=new LibraryFixture();
  populate(fixture);
  const respond=localMCP(fixture.store,()=>{});
  const first=connect(),other=connect();
  const pending=respond(search,false,first);
  const concurrent=respond(search,false,other);
  expect(JSON.parse((await respond(search,false,first))!).error.code).toBe(-32602);
  await respond(cancel,false,first);
  const reused=respond(search,false,first);
  expect(await pending).toBeUndefined();
  expect(await concurrent).toContain(fixture.id);
  expect(await reused).toContain(fixture.id);
  const controller=new AbortController();
  const disconnected=respond(search,false,connect(controller));
  controller.abort();
  expect(await disconnected).toBeUndefined();
  const transcript=respond(JSON.stringify({jsonrpc:"2.0",id:1,method:"tools/call",params:{name:"get_meeting_transcript",
    arguments:{meeting_id:fixture.id,wait:true}}}),false,first);
  await respond(cancel,false,first);
  expect(await transcript).toBeUndefined();
});

test("MCP withholds results on trash or disabling the service while the search yields",async()=>{
  using fixture=new LibraryFixture();
  populate(fixture);
  const {store,id}=fixture;
  const respond=localMCP(store,()=>{});
  const hidden=respond(search,false,connect());
  store.library.organize({id,trashed:true});
  expect(JSON.parse((await hidden)!).result.isError).toBe(true);
  store.library.organize({id,trashed:false});
  const disabled=respond(search,false,connect());
  store.preferences.save({...store.preferences.read(),mcp:"off"});
  expect(JSON.parse((await disabled)!).error.code).toBe(-32000);
});
