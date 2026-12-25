import { afterEach, beforeEach, expect, spyOn, test } from "bun:test";
import { mkdirSync, mkdtempSync, rmSync } from "node:fs";
import { join, resolve } from "node:path";
import { dataFolder } from "../src/storage/directory";
import { Store } from "../src/storage/store";
import { localMCP } from "../src/main/local-mcp";
import { canvasImages } from "../src/main/canvas-image";
import { canvasData, exampleCanvas } from "../src/contract/canvas";
import { listenLocal } from "../src/platform/local-socket";
import { registration } from "../src/contract/mcp-registration";
import { mcpSkillNames } from "../src/contract/mcp-skills";
import { guideTool } from "../src/main/guide-tool";
import { testImage } from "./fixtures/library";

let home:string, root:string, store:Store;
const meeting_id = crypto.randomUUID();
beforeEach(()=>{
  home=mkdtempSync(process.platform==="darwin" ? "/private/tmp/dahlia-mcp-" : "/tmp/dahlia-mcp-");
  root=join(home,"Library/Application Support/Dahlia Bun");
  store=new Store(root);
  store.materialize({id:meeting_id,title:"朝会",created:1,note:"非公開"});
});
afterEach(()=>{ store.close(); rmSync(home,{recursive:true,force:true}); });

function caller(respond:ReturnType<typeof localMCP>) {
  return async (name:string,args:object,write=true)=>JSON.parse((await respond(JSON.stringify({jsonrpc:"2.0",id:0,
    method:"tools/call",params:{name,arguments:args}}),write))!);
}

const speech=(text:string,startMs=0)=>({source:"mic" as const,startMs,endMs:startMs+500,text});

test("transcript accepts fractional seconds, keeps bounds on resume and still requires integral page sizes",async()=>{
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const call=caller(localMCP(store,()=>{}));
  const {recording}=store.beginRecording(meeting_id);
  for (const time of [249,250,749,750]) store.live.append(recording,speech(String(time),time));
  const read=async (args:object)=>(await call("get_meeting_transcript",{meeting_id,from_elapsed_seconds:0.25,to_elapsed_seconds:0.75,...args})).result;
  const first=JSON.parse((await read({limit:1})).content[0].text);
  expect(first.workspace).toEqual({id:store.workspace, name:"Personal"});
  expect(first.segments[0].id).toBeString();
  expect(first.segments[0].id).toBe(first.segments[0].segment_id);
  expect(first.segments.map((row:{text:string})=>row.text)).toEqual(["250"]);
  const last=JSON.parse((await read({after:first.next_after})).content[0].text);
  expect(last.segments.map((row:{text:string})=>row.text)).toEqual(["749"]);
  expect((await read({after:first.next_after,to_elapsed_seconds:0.751})).content[0].text).toBe("invalid_transcript_after");
  for (const args of [{limit:1.5},{from_elapsed_seconds:-0.1},{to_elapsed_seconds:0.25},{to_elapsed_seconds:"1"},{from_elapsed_seconds:null}]) {
    expect((await read(args)).isError).toBeTrue();
  }
});

test("transcript after follows saved speech only and rejects cross-scope, late inserts and replacement",async()=>{
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const call=caller(localMCP(store,()=>{}));
  const read=async (args:object={})=>{
    const {result}=await call("get_meeting_transcript",{meeting_id,...args});
    const text=result.content[0].text;
    return result.isError ? text : JSON.parse(text);
  };
  const {recording} = store.beginRecording(meeting_id);
  store.recordings.started(recording,1000);
  const empty=await read();
  expect(empty.segments).toEqual([]);
  const waiting=read({wait:true,after:empty.next_after});
  store.live.append(recording,speech("first",2000));
  const first=await waiting;
  expect(first.segments[0]).toMatchObject({text:"first",elapsed_seconds:2,started_at:"1970-01-01T00:00:03.000Z"});
  expect((await read({after:first.next_after})).segments).toEqual([]);
  expect(await read({after:first.next_after,from_elapsed_seconds:1})).toBe("invalid_transcript_after");
  expect(await read({after:"!"})).toBe("invalid_transcript_after");
  store.live.append(recording,speech("late"));
  expect(await read({after:first.next_after})).toBe("transcript_changed_refetch_without_after");
  const head=await read({limit:1});
  expect(head.segments[0].text).toBe("late");
  expect((await read({cursor:head.next_cursor})).segments[0].text).toBe("first");
  expect((await read({to_elapsed_seconds:2})).segments).toHaveLength(1);
  store.recordings.finish(recording,"finished");
  store.recordings.saveTranscript(recording,[speech("final")]);
  expect(await read({after:head.next_after})).toBe("transcript_changed_refetch_without_after");
  const last=await read();
  const {recording:extra} = store.beginRecording(meeting_id);
  store.live.append(extra,speech("more"));
  expect((await read({after:last.next_after})).segments[0].text).toBe("more");
});

test("stream negotiation, save order, resume, replay, cancellation and visibility",async()=>{
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const {recording} = store.beginRecording(meeting_id);
  store.live.append(recording,speech("first",2000));
  store.live.append(recording,speech("late"));
  const respond=localMCP(store,()=>{});
  const controller=new AbortController();
  const output:{method:string;params:Record<string,any>}[]=[];
  const connection={signal:controller.signal,send:(line:string)=>output.push(JSON.parse(line))};
  const _meta={"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}};
  const request=async (method:string,params:object={},id:number|null=1)=>{
    const reply=await respond(JSON.stringify({jsonrpc:"2.0",method,params,id:id ?? undefined}),false,connection);
    return reply ? JSON.parse(reply) : undefined;
  };
  try {
    expect((await request("events/list")).error.code).toBe(-32601);
    expect((await request("server/discover")).error.code).toBe(-32602);
    expect((await request("server/discover",{_meta})).result.resultType).toBe("complete");
    const {name}=(await request("events/list",{_meta})).result.events[0];
    const params={name,_meta,arguments:{meeting_id},heartbeatMs:100};
    expect(await request("events/stream",params)).toBeUndefined();
    expect(output[0]?.params).toMatchObject({heartbeatMs:5000,truncated:false});
    expect(output.slice(1).map(item=>item.params.data.text)).toEqual(["first","late"]);
    const cursor=output[1]!.params.cursor;
    await request("notifications/cancelled",{requestId:1},null);
    await request("events/stream",{...params,cursor},2);
    expect(output.at(-1)?.params.data.text).toBe("late");
    expect(output.at(-1)?.params._meta["io.modelcontextprotocol/subscriptionId"]).toBe(2);
    store.recordings.finish(recording,"finished");
    store.recordings.saveTranscript(recording,[speech("final")]);
    await Bun.sleep(460);
    expect(output).toHaveLength(7);
    expect(output.at(-2)?.params.truncated).toBeTrue();
    expect(output.at(-1)?.params.data.text).toBe("final");
    store.library.organize({id:meeting_id,trashed:true});
    await Bun.sleep(450);
    expect(output.at(-1)?.params.error.code).toBe(-32023);
  } finally { controller.abort(); }
});

test("MCP enforces access on every call and hides notes, trash and stale revisions",async()=>{
  const changes:string[]=[];
  const respond=localMCP(store,id=>changes.push(id));
  const call=caller(respond);
  const params={meeting_id,body:"共有",base:null};
  expect((await call("query_meetings",{})).error).toBeDefined();
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  expect((await call("update_meeting_summary",params)).error).toBeDefined();
  expect(JSON.stringify(await call("query_meetings",{query:"非公開"}))).not.toContain(meeting_id);
  expect(JSON.stringify(await call("get_meetings",{meeting_ids:[meeting_id]}))).not.toContain("非公開");
  expect((await call("query_meetings",{workspace_id:"other"})).error).toBeDefined();
  store.preferences.save({...store.preferences.read(),mcp:"write"});
  expect((await call("update_meeting_summary",params,false)).error).toBeDefined();
  expect((await call("update_meeting_summary",params)).result.content[0].text).toContain("revision");
  expect((await call("update_meeting_summary",{...params,body:"上書き"})).result.isError).toBe(true);
  expect(changes).toEqual([meeting_id]);
  expect(JSON.stringify(await call("query_meetings",{query:"共有"}))).toContain(meeting_id);
  store.library.organize({id:meeting_id,trashed:true});
  expect((await call("get_meetings",{meeting_ids:[meeting_id]})).result.isError).toBe(true);
  store.preferences.save({...store.preferences.read(),mcp:"off"});
  expect((await call("query_projects",{})).error).toBeDefined();
});

test("MCP batch reads preserve request order and expose per-ID errors without disclosing trash", async () => {
  store.preferences.save({...store.preferences.read(), mcp:"read"});
  const call = caller(localMCP(store, () => {}));
  store.materialize({id:"hidden", created:2, title:"Private title", note:""});
  store.library.organize({id:"hidden", trashed:true});
  store.materialize({id:"second", created:3, title:"Other", note:""});
  const meeting_ids = ["second", "hidden", " ", meeting_id, "missing"];
  const {result} = await call("get_meetings", {meeting_ids});
  expect(result.isError).not.toBeTrue();
  expect(JSON.stringify(result)).not.toContain("Private title");
  expect(JSON.stringify(result)).not.toContain("非公開");
  expect(result.structuredContent).toMatchObject({
    meetings:[{workspace:{id:store.workspace}, meeting:{id:"second", name:"Other"}},
      {meeting:{id:meeting_id, name:"朝会", status:"TRANSCRIPT_NOT_FOUND"}}],
    errors:[{index:1, id:"hidden", code:"not_found"}, {index:2, id:" ", code:"invalid_id"}, {index:4, id:"missing", code:"not_found"}],
  });
  expect(JSON.parse(result.content[0].text)).toEqual(result.structuredContent);
  const single = {meeting_ids:[meeting_id]};
  const legacy = (await call("get_meetings", single)).result;
  expect(JSON.parse(legacy.content[0].text)[0].id).toBe(meeting_id);
  const markdown = (await call("get_meetings", {...single, summary_format:"markdown"})).result;
  expect(JSON.parse(markdown.content[0].text)).toEqual(legacy.structuredContent);
  for (const args of [{...single, summary_format:"other"}, {meeting_ids:[1]}, {meeting_ids:[]},
    {meeting_ids:[meeting_id, meeting_id]}, {meeting_ids:[...meeting_ids, "sixth"]}]) {
    expect((await call("get_meetings",args)).result.isError).toBeTrue();
  }
});

test("MCP requires a fresh revision even when a previous summary becomes current again",async()=>{
  store.preferences.save({...store.preferences.read(),mcp:"write"});
  const call=caller(localMCP(store,()=>{}));
  const read=async()=>JSON.parse((await call("get_meetings",{meeting_ids:[meeting_id]})).result.content[0].text)[0];
  const key={id:meeting_id,kind:"summary"} as const;
  const first=store.documents.save({...key,body:"最初",base:null});
  const stale=await read();
  const second=store.documents.save({...key,body:"次",base:first.current});
  store.documents.save({...key,body:first.body,base:second.current,restoreFrom:first.currentVersion});
  const current=await read();
  expect(current.summary).toBe(stale.summary);
  expect(current.revision).not.toBe(stale.revision);
  const write=(base:string)=>call("update_meeting_summary",{meeting_id,base,body:"訂正"});
  expect((await write(stale.revision)).result.isError).toBeTrue();
  expect((await write(current.revision)).result.isError).not.toBeTrue();
  expect((await read()).summary).toBe("訂正");
});

test("Local Canvas supports both input formats, workspace scoping and revocation during validation",async()=>{
  store.preferences.save({...store.preferences.read(),mcp:"write"});
  const events:string[]=[];
  const call=caller(localMCP(store,(id,kind)=>events.push(`${id}:${kind}`)));
  const address={meeting_id,workspace_id:store.workspace};
  const put=(args:object)=>call("update_meeting_canvas",{...address,...args});
  const read=async()=>JSON.parse((await call("get_meeting_canvas",address)).result.content[0].text);
  const link=`dahlia-bun://meetings/${meeting_id}/canvas`;
  expect(await read()).toMatchObject({revision:null,canvas_url:link,node_ids:[],group_ids:[]});
  expect((await put({workspace_id:"other",canvas:exampleCanvas})).error.code).toBe(-32602);
  expect((await put({canvas:exampleCanvas,body:"{}"})).result.isError).toBeTrue();
  expect((await put({body:JSON.stringify(exampleCanvas)})).result.isError).toBeTrue();
  const first=JSON.parse((await put({canvas:exampleCanvas})).result.content[0].text);
  expect(first.canvas_url).toBe(link);
  expect(await read()).toMatchObject({revision:first.revision,canvas_url:link,node_ids:["topic","action"]});
  const body=JSON.stringify({...exampleCanvas,name:"Two"});
  expect((await put({body,base:null})).result.isError).toBeTrue();
  const second=JSON.parse((await put({body,base:first.revision})).result.content[0].text);
  const pending=put({canvas:exampleCanvas});
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  expect((await pending).result.isError).toBeTrue();
  expect((await read()).revision).toBe(second.revision);
  expect(events).toEqual(Array(2).fill(`${meeting_id}:canvas`));
});

test("Canvas snapshots check crop, current revision, access and visibility across asynchronous rendering",async()=>{
  const key={id:meeting_id,kind:"canvas"} as const;
  const {current}=store.documents.save({...key,body:JSON.stringify(exampleCanvas),base:null});
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const image=canvasImages(store,async input=>{
    expect(input.crop).toBe("topic");
    return {data:"YQ==",mimeType:"image/jpeg",width:30,height:20};
  });
  const call=caller(localMCP(store,()=>{},image));
  const render=(crop="topic")=>call("get_meeting_canvas_image",{meeting_id,crop});
  expect(JSON.parse((await call("get_meeting_canvas",{meeting_id})).result.content[0].text).node_ids).toEqual(["topic","action"]);
  expect((await render("missing")).result.isError).toBeTrue();
  expect((await render()).result.content[0].mimeType).toBe("image/jpeg");
  const stale=render(), busy=render();
  store.documents.save({...key,body:JSON.stringify({...exampleCanvas,name:"Updated"}),base:current});
  expect((await busy).result.isError).toBeTrue();
  expect((await stale).result.isError).toBeTrue();
  const hidden=render();
  store.library.organize({id:meeting_id,trashed:true});
  expect((await hidden).result.isError).toBeTrue();
  store.library.organize({id:meeting_id,trashed:false});
  const denied=render();
  store.preferences.save({...store.preferences.read(),mcp:"off"});
  expect((await denied).error.code).toBe(-32000);
});

test("MCP skill discovery, digests and direct reads use the current write scope",async()=>{
  store.preferences.save({...store.preferences.read(),mcp:"write"});
  const respond=localMCP(store,()=>{});
  const _meta={"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientCapabilities":{}};
  const invoke=async (method:string,uri?:string,write=true)=>JSON.parse((await respond(JSON.stringify({
    jsonrpc:"2.0",id:1,method,params:{uri,_meta},
  }),write))!);
  const discovery=(await invoke("server/discover")).result;
  expect(discovery.capabilities.extensions["io.modelcontextprotocol/skills"]).toEqual({});
  const {skills}=(await invoke("skills/list")).result;
  expect(skills.map((entry:{frontmatter:{name:string}})=>entry.frontmatter.name)).toEqual(mcpSkillNames("write"));
  const root=resolve(import.meta.dir,"../src/main/bundled-skills");
  const paths=Array.from(new Bun.Glob("**/*.md").scanSync(root)).sort();
  const listed=(await invoke("resources/list")).result.resources.map((file:{uri:string})=>file.uri);
  expect(listed.sort()).toEqual(paths.map(path=>`skill://dahlia/${path}`));
  const published:string[]=[];
  for (const entry of skills) {
    expect(entry.uri).toBe(`skill://dahlia/${entry.frontmatter.name}/SKILL.md`);
    expect(discovery.instructions).toContain(entry.uri);
    expect((await invoke("skills/get",entry.uri)).result.skill).toEqual(entry);
    expect((await invoke("skills/get",entry.uri.replace("dahlia/","dahlia-bun/"))).result.skill).toEqual(entry);
    for (const resource of entry.resources) {
      const {uri}=resource;
      published.push(uri);
      const path=uri.slice("skill://dahlia/".length);
      expect(path.startsWith(`${entry.frontmatter.name}/`)).toBeTrue();
      const text=await Bun.file(join(root,path)).text();
      const result=(await invoke("resources/read",uri)).result;
      expect(result).toMatchObject({cacheScope:"private",ttlMs:300000,contents:[{uri,text,mimeType:"text/markdown"}]});
      expect(resource).toEqual({uri,size:Buffer.byteLength(text),digest:`sha256:${Bun.SHA256.hash(text,"hex")}`});
      if (uri!==entry.uri) expect((await invoke("skills/get",uri)).error.code).toBe(-32602);
      else for (const link of text.matchAll(/\]\((references\/[^)]+)\)/g)) expect(listed).toContain(uri.replace("SKILL.md",link[1]));
      if (path.endsWith("diagram.md")) expect(canvasData(text.split("```json")[1]!.split("```")[0]!).input).toEqual(exampleCanvas);
    }
  }
  expect(published.sort()).toEqual(listed);
  const read=(await invoke("resources/list",undefined,false)).result.resources.map((file:{uri:string})=>file.uri);
  expect(read).toEqual(listed.filter((uri:string)=>!uri.includes("summary-editor/") && !uri.includes("meeting-canvas/")));
  const old="skill://dahlia-bun/dahlia-guide/SKILL.md";
  expect((await invoke("resources/read",old)).result.contents[0]).toMatchObject({uri:old,mimeType:"text/markdown"});
  for (const uri of ["skill://dahlia/dahlia-guide/../summary-editor/SKILL.md",old+"?q=1",old+"/",old.replace("SKILL","%53KILL")]) {
    expect((await invoke("resources/read",uri)).error.code).toBe(-32602);
  }
  const restricted="skill://dahlia/summary-editor/references/evidence.md";
  expect((await invoke("resources/read",restricted,false)).error.code).toBe(-32602);
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  expect((await invoke("skills/get","skill://dahlia/meeting-canvas/SKILL.md")).error.code).toBe(-32602);
  expect((await invoke("resources/read",restricted.replace("dahlia/","dahlia-bun/"))).error.code).toBe(-32602);
  expect((await invoke("server/discover")).result.instructions).not.toContain("summary-editor");
  expect((await invoke("skills/list")).result.skills).toHaveLength(5);
  store.preferences.save({...store.preferences.read(),mcp:"off"});
  expect((await invoke("resources/read",old)).error.code).toBe(-32000);
});

test("direct chats can look up exactly the static guide references without enabling Local MCP",async()=>{
  expect(store.preferences.read().mcp).toBe("off");
  for (const topic of ["recording","summaries","conversations","access"]) {
    const text=await guideTool.execute("dahlia_guide",{topic});
    expect(text).toBe(await Bun.file(resolve(import.meta.dir,`../src/main/bundled-skills/dahlia-guide/references/${topic}.md`)).text());
    expect(text).not.toContain(meeting_id);
  }
  for (const args of [{topic:"__proto__"},{topic:"../other"},{topic:"access",meeting_id},{}, {topic:["access"]}]) {
    expect(()=>guideTool.execute("dahlia_guide",args)).toThrow();
  }
});

test("bundled navigation and recording help use the Dashboard entry and current footer",async()=>{
  const navigation=await guideTool.execute("dahlia_guide",{topic:"conversations"});
  expect(navigation).toContain("sidebar tabs (Meetings, Projects, Chat)");
  expect(navigation).toContain("Dashboard (⌃0)");
  expect(navigation).toContain("right edge of the footer");
  const recording=await guideTool.execute("dahlia_guide",{topic:"recording"});
  expect(recording).toContain("Dashboard → Pending recordings");
  expect(recording).not.toContain("Home → Pending recordings");
  expect(await guideTool.execute("dahlia_guide",{topic:"summaries"})).toContain("even on Dashboard");
});

test("project tools require separate opt-in and protect concurrent project edits and stale assignments",async()=>{
  const changes:string[]=[];
  const call=caller(localMCP(store,id=>changes.push(id)));
  const setup={name:"Alpha",description:"Private AI instructions",workspace_id:store.workspace};
  store.preferences.save({...store.preferences.read(),mcp:"write"});
  expect((await call("create_project",setup)).error.code).toBe(-32602);
  store.preferences.save({...store.preferences.read(),mcp:"organize"});
  expect((await call("create_project",setup,false)).error.code).toBe(-32602);
  expect((await call("create_project",{...setup,workspace_id:"another"})).error.code).toBe(-32602);
  const read=async(name:string,args:object)=>JSON.parse((await call(name,args)).result.content[0].text);
  expect((await read("list_workspaces",{})).workspaces[0]).toMatchObject({workspace_id:store.workspace,account_id:"local"});
  const {project:{project_id,revision}}=await read("create_project",setup);
  expect(JSON.stringify(await call("get_project",{project_id},false))).not.toContain(setup.description);
  const expected=store.library.projects()[0];
  expect((await read("update_project",{project_id,revision,name:"Beta"})).changed).toBeTrue();
  expect((await call("update_project",{project_id,revision,name:"stale"})).result.isError).toBeTrue();
  expect(()=>store.library.project({...expected,expected,name:"stale"})).toThrow("変更");
  const other=store.library.project({name:"Other",instructions:""});
  store.library.organize({id:meeting_id,projectId: other});
  const add={meeting_id,project_id,expected_project_id:other};
  expect((await read("set_meeting_project_assignment",add)).project_id).toBe(project_id);
  expect((await read("get_project",{project_id})).projects[0]).toMatchObject({name:"Beta",direct_meeting_count:1});
  expect((await call("remove_meeting_project_assignment",{meeting_id,expected_project_id:other})).result.isError).toBeTrue();
  expect((await read("remove_meeting_project_assignment",{meeting_id,expected_project_id:project_id})).project_id).toBeNull();
  store.library.organize({id:meeting_id,trashed:true});
  expect((await call("set_meeting_project_assignment",add)).result.isError).toBeTrue();
  expect(changes).toEqual([project_id,project_id,meeting_id,meeting_id]);
});

test("meeting and screenshot pages bind filters, exclude hidden content and return cropped bytes",async()=>{
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const call=caller(localMCP(store,()=>{}));
  const read=async(name:string,args:object)=>JSON.parse((await call(name,args)).result.content[0].text);
  store.library.link({event:"e",series:"series",title:"Weekly",start:1,end:20,url:"",participants:"Alex, Owner",
    attendees:[{email:"Alex@example.org",displayName:"Alex Lee"},{email:"pat@example.net"}]},meeting_id);
  store.materialize({id:"second",created:2,title:"Second",note:""});
  expect((await read("query_meetings",{query:"WeEk",simple:true})).meetings).toMatchObject([{id:meeting_id}]);
  expect((await call("query_meetings",{simple:"true"})).result.isError).toBeTrue();
  const {next_cursor}=await read("query_meetings",{limit:1});
  expect((await read("query_meetings",{cursor:next_cursor})).meetings[0].id).toBe(meeting_id);
  expect((await call("query_meetings",{cursor:next_cursor,attendee:"Alex"})).result.isError).toBeTrue();
  const page=await read("query_meetings",{attendee:"alex",ical_uid:"series",created_from:new Date(1).toISOString(),created_before:new Date(2).toISOString()});
  expect(page.meetings.map((row:{id:string})=>row.id)).toEqual([meeting_id]);
  expect(JSON.stringify(page)).not.toContain("example.org");
  expect((await read("query_meetings",{attendee:"owner"})).meetings).toEqual([]);
  for (const attendee of ["LEE","example.NET"]) {
    expect((await read("query_meetings",{attendee})).meetings).toMatchObject([{id:meeting_id}]);
  }
  const contacts = [{email:"alex@example.org",display_name:"Alex Lee"},{email:"pat@example.net"}];
  const details = await read("get_meetings",{meeting_ids:[meeting_id,"second"]});
  expect(details[0].attendees).toEqual(contacts);
  expect(details[1]).not.toHaveProperty("attendees");
  expect((await read("get_meetings",{meeting_ids:[meeting_id],summary_format:"structured"})).meetings[0].attendees).toEqual(contacts);
  const shot=store.addShot(meeting_id,testImage("jpeg",1),200);
  const cropped=testImage("webp",3);
  store.editImage(meeting_id,shot,0,{left:0,top:0,right:.5,bottom:1},cropped,"OCR".repeat(200));
  const hidden=store.addShot(meeting_id,testImage("jpeg",2),201);
  store.documents.annotate({id:meeting_id,shot:hidden,caption:"Secret OCR",hidden:true});
  const found=await read("query_screenshots",{query:"ocr"});
  expect(found).toMatchObject({search_scope:"device_retained_text",workspace:{id:store.workspace,name:"Personal"}});
  expect((await read("query_screenshots",{meeting_id})).search_scope).toBeUndefined();
  expect(found.screenshots).toHaveLength(1);
  expect(found.screenshots[0].detected_text).toHaveLength(320);
  expect(found.screenshots[0].mime_type).toBe("image/webp");
  const args={screenshot_ids:[hidden,shot]};
  const {result}=await call("get_screenshots",args);
  expect(result.content[1]).toEqual({type:"image",mimeType:"image/webp",data:Buffer.from(cropped).toString("base64")});
  expect(result.content[0].text).not.toContain("Secret");
  expect(JSON.parse(result.content[0].text).screenshots[0].detected_text).toHaveLength(600);
  expect((await call("get_screenshots",{...args,include_images:false})).result.content).toHaveLength(1);
  expect((await call("get_screenshots",{screenshot_ids:[""]})).result.isError).toBeTrue();
  store.library.organize({id:meeting_id,trashed:true});
  expect((await read("get_screenshots",args)).screenshots).toHaveLength(0);
});

test("large screenshot reads return explicit JPEG previews without replacing stored PNG bytes",async()=>{
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const png=new Uint8Array(5_750_001);
  png.set(testImage("png"));
  const shot=store.addShot(meeting_id,png,200);
  const preview=testImage("jpeg",1,2,3);
  const inputs:Uint8Array[]=[];
  const call=caller(localMCP(store,()=>{},undefined,async(image,signal)=>{
    signal.throwIfAborted();
    inputs.push(image);
    return Buffer.from(preview).toString("base64");
  }));
  const args={screenshot_ids:[shot]};
  expect((await call("get_screenshots",{...args,include_images:false})).result.content).toHaveLength(1);
  expect(inputs).toHaveLength(0);
  const {result}=await call("get_screenshots",args);
  expect(JSON.parse(result.content[0].text).screenshots[0]).toMatchObject({screenshot_id:shot,mime_type:"image/jpeg",original_mime_type:"image/png",is_preview:true});
  expect(result.content[1]).toEqual({type:"image",mimeType:"image/jpeg",data:Buffer.from(preview).toString("base64")});
  expect((await call("get_screenshot",{meeting_id,screenshot_id:shot})).result.content[0]).toEqual(result.content[1]);
  expect(store.imageBytes(meeting_id,shot)).toEqual(png);
  store.materialize({id:"other",created:2,title:"Other",note:""});
  expect((await call("get_screenshot",{meeting_id:"other",screenshot_id:shot})).result.isError).toBeTrue();
  expect(inputs).toHaveLength(2);
});

test.each(["hidden","edited","disabled","cancelled"])("large screenshot preview rejects %s while encoding",async(change)=>{
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const png=new Uint8Array(5_750_001);
  png.set(testImage("png"));
  const shot=store.addShot(meeting_id,png,200);
  const controller=new AbortController();
  const respond=localMCP(store,()=>{},undefined,async()=>{
    if (change==="hidden") store.documents.annotate({id:meeting_id,shot,caption:"",hidden:true});
    if (change==="edited") store.editImage(meeting_id,shot,0,{left:0,top:0,right:.5,bottom:1},testImage("webp"),"");
    if (change==="disabled") store.preferences.save({...store.preferences.read(),mcp:"off"});
    if (change==="cancelled") controller.abort();
    return Buffer.from(testImage("jpeg")).toString("base64");
  });
  const response=await respond(JSON.stringify({jsonrpc:"2.0",id:1,method:"tools/call",
    params:{name:"get_screenshots",arguments:{screenshot_ids:[shot]}}}),true,{signal:controller.signal,send(){}});
  if (change==="cancelled") expect(response).toBeUndefined();
  else {
    expect(response).not.toContain('"type":"image"');
    const parsed=JSON.parse(response!);
    expect(parsed.error!==undefined || parsed.result?.isError===true).toBeTrue();
  }
});

test("screenshot response budgets still bound batches and recheck earlier images after a preview",async()=>{
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const medium=new Uint8Array(3_000_000);
  medium.set(testImage("png"));
  const first=store.addShot(meeting_id,medium,200);
  const second=store.addShot(meeting_id,medium,201);
  const plain=caller(localMCP(store,()=>{}));
  expect((await plain("get_screenshots",{screenshot_ids:[first,second]})).result.isError).toBeTrue();
  const large=new Uint8Array(5_750_001);
  large.set(testImage("png"));
  const last=store.addShot(meeting_id,large,202);
  const call=caller(localMCP(store,()=>{},undefined,async()=>{
    store.documents.annotate({id:meeting_id,shot:first,caption:"",hidden:true});
    return Buffer.from(testImage("jpeg")).toString("base64");
  }));
  const {result}=await call("get_screenshots",{screenshot_ids:[first,last]});
  expect(result.isError).toBeTrue();
  expect(result.content.every((item:{type:string})=>item.type!=="image")).toBeTrue();
});

test.each(["success","failure","cancelled"])("screenshot image reads are single-flight across connections and release after %s",async(outcome)=>{
  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const png=new Uint8Array(5_750_001);
  png.set(testImage("png"));
  const shot=store.addShot(meeting_id,png,200);
  const encoded=Buffer.from(testImage("jpeg")).toString("base64");
  const pending=Promise.withResolvers<string>(), started=Promise.withResolvers<void>();
  let encodes=0;
  using reads=spyOn(store,"imageBytes");
  const respond=localMCP(store,()=>{},undefined,async()=>{
    if (++encodes===1) { started.resolve(); return pending.promise; }
    return encoded;
  });
  const controller=new AbortController();
  const firstConnection={signal:controller.signal,send(){}};
  const otherConnection={signal:new AbortController().signal,send(){}};
  const invoke=async(id:number,name:string,args:object,connection=otherConnection)=>{
    const response=await respond(JSON.stringify({jsonrpc:"2.0",id,method:"tools/call",params:{name,arguments:args}}),true,connection);
    return response ? JSON.parse(response) : undefined;
  };
  const first=invoke(1,"get_screenshots",{screenshot_ids:[shot]},firstConnection);
  try {
    await started.promise;
    expect((await invoke(1,"get_screenshots",{screenshot_ids:[shot]},firstConnection)).error.code).toBe(-32602);
    expect((await invoke(2,"get_screenshot",{meeting_id,screenshot_id:shot})).result).toMatchObject({isError:true});
    expect(reads).toHaveBeenCalledTimes(1);
    expect(encodes).toBe(1);
    expect((await invoke(3,"get_screenshots",{screenshot_ids:[shot],include_images:false})).result.content).toHaveLength(1);
    if (outcome==="cancelled") {
      controller.abort();
      expect((await invoke(5,"get_screenshot",{meeting_id,screenshot_id:shot})).result.isError).toBeTrue();
      expect(reads).toHaveBeenCalledTimes(1);
    }
    if (outcome==="failure") pending.reject(new Error("Encoder failed"));
    else pending.resolve(encoded);
    const completed=await first;
    if (outcome==="cancelled") expect(completed).toBeUndefined();
    else if (outcome==="failure") expect(completed.result.isError).toBeTrue();
    else expect(completed.result.content[1].type).toBe("image");
    expect((await invoke(4,"get_screenshot",{meeting_id,screenshot_id:shot})).result.content[0].type).toBe("image");
    expect(encodes).toBe(2);
  } finally { pending.resolve(encoded); await first; }
});

test("registration retains spaces and quotes in app paths, and only adds write on request",()=>{
  const command="/Local O'Neil/Dahlia Bun";
  expect(JSON.parse(registration("mcp.json",false,command,["run"])).mcpServers.dahliaBun).toEqual({command,args:["run"]});
  expect(registration("Codex",true,command,["run"])).toBe("codex mcp add dahliaBun -- '/Local O'\\''Neil/Dahlia Bun' 'run' '--write'");
  expect(registration("Claude Code",false,command,[])).not.toContain("--write");
});

test.each([undefined,"0123456789abcdef"])("stdio proxy uses the private socket for profile %s",async profile=>{
  const directory=join(home,dataFolder(profile));
  expect(Buffer.byteLength(directory)).toBeLessThanOrEqual(Buffer.byteLength(root));
  if (profile) mkdirSync(directory,{mode:0o700,recursive:true});

  store.preferences.save({...store.preferences.read(),mcp:"read"});
  const close=await listenLocal(directory,localMCP(store,()=>{}),store.workspace);
  const child=Bun.spawn([process.env.DAHLIA_TEST_BUN ?? process.execPath,"--no-install",resolve("src/platform/dahlia-mcp.ts"),"--workspace-id",store.workspace,...profile ? ["--dev-profile",profile] : []],
    {env:{HOME:home},stdin:"pipe",stdout:"pipe",stderr:"inherit"});
  try {
    const uri="skill://dahlia/dahlia-guide/references/recording.md";
    for (const method of ["initialize","notifications/initialized","tools/list","tools/call","resources/list","resources/read"]) {
      child.stdin.write(JSON.stringify({jsonrpc:"2.0",method,id:method.startsWith("notifications/") ? undefined : method,
        params:method==="resources/read" ? {uri} : {name:"query_meetings",arguments:{query:"朝会"}}})+"\n");
    }
    await child.stdin.flush();
    const reader=child.stdout.pipeThrough(new TextDecoderStream()).getReader();
    let output="";
    while (output.split("\n").length<6) {
      const {value,done}=await reader.read();
      if (done) break;
      output+=value;
    }
    const frames=output.trim().split("\n").map(line=>JSON.parse(line));
    expect(frames.map(frame=>frame.id).sort()).toEqual(["initialize","resources/list","resources/read","tools/call","tools/list"]);
    const results=new Map(frames.map(frame=>[frame.id,frame.result]));
    expect(results.get("tools/list").tools.some((tool:{name:string})=>tool.name.startsWith("update"))).toBe(false);
    expect(results.get("tools/call").content[0].text).toContain(meeting_id);
    expect(results.get("initialize").capabilities.extensions).toBeUndefined();
    expect(results.get("resources/read").contents[0].text).toContain("未処理の録音");
    expect(results.get("resources/list").resources.map((resource:{name:string})=>resource.name).filter((name:string)=>!name.includes("/")).sort()).toEqual([
      "dahlia-guide","meeting-live-follow","meeting-reviewer","meeting-search","projects-optimizer"]);
  } finally { close(); child.kill(); await child.exited; }
});
