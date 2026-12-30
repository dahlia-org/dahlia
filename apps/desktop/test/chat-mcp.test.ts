import { expect, test } from "bun:test";
import type { ChatRequest } from "../src/contract/assistant";
import type { ToolAccess } from "../src/contract/provider";
import { canSteer } from "../src/contract/chat-queue";
import { chatMcp } from "../src/main/chat-mcp";
import { MeetingReadBudget } from "../src/main/meeting-tools";
import { operationOutcome } from "../src/main/operation-summary";
import { LibraryFixture } from "./fixtures/library";
import { assistantRequests, assistantService, automaticModel } from "./fixtures/assistant";
import { Assistant } from "../src/main/assistant";
import { connections } from "../src/main/connections";
import { initial } from "./fixtures/agent-conversation";

const server="dahlia";

test("persistent MCP discovery coexists with explicit services but never live transcripts",async()=>{
  for (const live of [true,false]) {
    using fixture=new LibraryFixture();
    const {store,id,root}=fixture;
    let discoveries=0;
    const done=Promise.withResolvers<void>();
    const {provider,errors}=assistantService(store,async()=>{done.resolve();return "Done";});
    const registry=connections(root,"",()=>false,root);
    const service=new Assistant(store,provider,()=>{},{errors,media:{preview:async()=>""},connections:{
      ...registry,environment:async()=>({}),servers:()=>{discoveries++;return [];},
    }});
    const api=service.requests(()=>{});
    const extra=live ? {followTranscript:true as const} : {external:{host:"fixture.cloud.databricks.com",service:"system.ai.test"}};
    await api.sendChat({id,prompt:"Check",...extra});
    await done.promise;
    await Bun.sleep(0);
    expect(discoveries).toBe(live ? 0 : 1);
  }
});
const name="transcript.segment.finalized";
const speech=(text:string,startMs=0)=>({source:"mic" as const,startMs,endMs:startMs+500,text});

function client(tools:ToolAccess) {
  const call=async (name:string,params:object)=>JSON.parse(await tools.execute(name,params));
  return {
    call,names:tools.definitions.map(tool=>tool.name),
    subscribe:async (meeting_id:string,cursor?:string):Promise<string> =>
      (await call("subscribe_mcp_events",{server,name,arguments:{meeting_id},...(cursor && {cursor})})).subscription_id,
    read:(subscription_id:string,limit=50,wait_seconds=0)=>call("read_mcp_events",{subscription_id,wait_seconds,limit}),
    cancel:(subscription_id:string)=>call("unsubscribe_mcp_events",{subscription_id}),
  };
}

async function openChat({store}:LibraryFixture,request:ChatRequest) {
  const grant=Promise.withResolvers<ToolAccess>();
  const reply=Promise.withResolvers<string>();
  const api=assistantRequests(store,async input=>{ grant.resolve(input.tools!); return reply.promise; });
  const thread=await api.sendChat(request);
  const tools=await grant.promise;
  const finish=async ()=>{ reply.resolve("Done"); await Bun.sleep(0); };
  return {...client(tools),thread,api,finish};
}

test("manual chat offers only bundled read resources by default, even with Local MCP off",async()=>{
  using fixture=new LibraryFixture();
  const {id}=fixture;
  const chat=await openChat(fixture,{id,prompt:"Read the guide"});
  try {
    expect(chat.names).not.toContain("list_mcp_events");
    const {resources}=await chat.call("list_mcp_resources",{server});
    const uri="skill://dahlia/meeting-live-follow/SKILL.md";
    expect(resources).toContainEqual(expect.objectContaining({uri}));
    expect((await chat.call("read_mcp_resource",{server,uri})).contents[0].text).toContain(name);
    for (const params of [{uri},{server:"other",uri},{server,uri:"file:///etc"},{server,uri:"skill://dahlia/summary-editor/SKILL.md"},{server,uri,extra:true}]) {
      await expect(chat.call("read_mcp_resource",params)).rejects.toThrow();
    }
    await expect(chat.subscribe(id)).rejects.toThrow();
  } finally { await chat.finish(); }
  await expect(chat.call("list_mcp_resources",{server})).rejects.toThrow();
});

test("meeting opt-in is manual, single-meeting and single-turn, never a steer or automatic restart",async()=>{
  using fixture=new LibraryFixture();
  const {store,id,other}=fixture;
  const api=assistantRequests(store,async()=>{throw new Error("Not expected");});
  const request={id,prompt:"Follow this meeting",followTranscript:true} as const;
  expect(canSteer(request)).toBe(false);
  await expect(api.generate({...request,operation:"chat"})).rejects.toThrow();
  await expect(api.sendChat({...request,id:"",scope:"personal"})).rejects.toThrow();
  await expect(api.sendChat({...request,prompt:"/learn"})).rejects.toThrow();
  await expect(api.sendChat({...request,external:{host:"fixture.cloud.databricks.com",service:"test"}})).rejects.toThrow();
  const chat=await openChat(fixture,request);
  let subscription:string;
  try {
    expect((await chat.call("list_mcp_events",{server})).events[0].name).toBe(name);
    await expect(chat.subscribe(other)).rejects.toThrow();
    await expect(chat.subscribe(id,"invalid")).rejects.toThrow();
    subscription=await chat.subscribe(id);
    const waiting=chat.read(subscription,1,50);
    const {recording}=store.beginRecording(id);
    store.live.append(recording,speech("New speech"));
    expect((await waiting).items[0].data.text).toBe("New speech");
  } finally { await chat.finish(); }
  await expect(chat.read(subscription)).rejects.toThrow();
  const next=await openChat(fixture,{id,prompt:"Again",thread:chat.thread});
  expect(next.names).not.toContain("read_mcp_events");
  await next.finish();
});

test("resume in save order and deliver the reset separately even when limit is one",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const {recording}=store.beginRecording(id);
  store.live.append(recording,speech("first saved",2000));
  store.live.append(recording,speech("late"));
  const chat=await openChat(fixture,{scope:"personal",id:"",searchMeetings:true,prompt:"Follow"});
  try {
    const first=await chat.read(await chat.subscribe(id),1);
    expect(first).toMatchObject({more:true,items:[{type:"event",data:{text:"first saved"}}]});
    const sub=await chat.subscribe(id,first.items[0].cursor);
    const last=await chat.read(sub,1);
    expect(last.items[0].data.text).toBe("late");
    expect(await chat.read(sub)).toEqual({items:[],more:false,cursor:last.items[0].cursor});
    store.recordings.finish(recording,"finished");
    store.recordings.saveTranscript(recording,[speech("reprocessed")]);
    expect(await chat.read(sub,1)).toEqual({items:[{type:"truncated"}],more:true});
    const replay=await chat.read(sub,1);
    expect(replay.items[0].data.text).toBe("reprocessed");
    expect(operationOutcome("read_mcp_events",JSON.stringify(replay))).toEqual({status:"completed",output:{events:1}});
    store.library.organize({id,trashed:true});
    expect((await chat.read(sub)).items[0].type).toBe("ended");
    await expect(chat.read(sub)).rejects.toThrow();
  } finally { await chat.finish(); }
});

test("bounded subscriptions reject overlap, release pending reads on unsubscribe or stop, revalidate pending access",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const chat=await openChat(fixture,{id,prompt:"Follow",followTranscript:true});
  try {
    const sub=await chat.subscribe(id);
    for (let count=0;count<3;count++) await chat.subscribe(id);
    await expect(chat.subscribe(id)).rejects.toThrow();
    for (const [limit,wait] of [[0,0],[201,0],[2.5,0],[1,-1],[1,51]] as const) await expect(chat.read(sub,limit,wait)).rejects.toThrow();
    const waiting=chat.read(sub,1,50).catch(reason=>reason);
    await expect(chat.read(sub)).rejects.toThrow();
    expect(await chat.cancel(sub)).toEqual({cancelled:true});
    expect(await waiting).toMatchObject({name:"AbortError"});
    const another=await chat.subscribe(id);
    const changed=chat.read(another,1,50);
    store.preferences.save({...store.preferences.read(),model:"vision"});
    await expect(changed).rejects.toThrow();
    store.preferences.save({...store.preferences.read(),model:"mock"});
    const interrupted=chat.read(another,1,50).catch(reason=>reason);
    const target={id,thread:chat.thread};
    const {runId}=await chat.api.conversations(target);
    await chat.api.interrupt({...target,runId:runId!});
    expect(await interrupted).toMatchObject({name:"AbortError"});
  } finally { await chat.finish(); }
});

test("meeting queries and event reads share one budget, returning the last safe cursor on overflow",async()=>{
  using fixture=new LibraryFixture();
  const {id,store}=fixture;
  const {recording}=store.beginRecording(id);
  store.live.append(recording,speech("first"));
  store.live.append(recording,speech("a".repeat(65_000)));
  store.live.append(recording,speech("b".repeat(65_000)));
  const chat=await openChat(fixture,{scope:"personal",id:"",searchMeetings:true,prompt:"Follow"});
  try {
    const sub=await chat.subscribe(id);
    const cursor=(await chat.read(sub,1)).items[0].cursor;
    expect(await chat.read(sub)).toMatchObject({items:[{type:"ended"}],more:false,cursor});
    const resumed=await chat.subscribe(id,cursor);
    const page=await chat.read(resumed,1);
    expect(page.items[0].data.text.length).toBe(65_000);
    for (let count=0;count<13;count++) await chat.call("query_projects",{});
    expect(await chat.read(resumed)).toMatchObject({items:[{type:"ended"}],more:false,cursor:page.items[0].cursor});
  } finally { await chat.finish(); }
});

test("agent restrictions apply to direct chat tools and transcript subscriptions",async()=>{
  using fixture=new LibraryFixture();
  const id=fixture.store.assistant.saveAgent({...initial,...automaticModel,workerDenied:["get_meeting_transcript","schedule"]});
  const chat=await openChat(fixture,{id,scope:"agent",searchMeetings:true,prompt:"Search"});
  try {
    expect(chat.names).toContain("query_meetings");
    expect(chat.names).not.toContain("get_meeting_transcript");
    expect(chat.names).not.toContain("subscribe_mcp_events");
    expect(chat.names).not.toContain("schedule");
  } finally { await chat.finish(); }
});

test("only direct Agents with meeting search and the complete read policy may follow; no resource access",async()=>{
  using fixture=new LibraryFixture();
  const {store,id}=fixture;
  const access={agent:true,search:true,feed:store.feed,budget:new MeetingReadBudget(),signal:new AbortController().signal,validate:()=>{}};
  for (const tool of ["get_meeting_transcript","subscribe_mcp_events","read_mcp_events","unsubscribe_mcp_events","list_mcp_events"]) {
    expect(chatMcp({...access,policy:{denied:[tool],workers:{denied:[]}}})).toBeUndefined();
  }
  expect(chatMcp({...access,search:false})).toBeUndefined();
  const agent=store.assistant.saveAgent({...initial,...automaticModel});
  const chat=await openChat(fixture,{id:agent,scope:"agent",searchMeetings:true,prompt:"Follow"});
  try {
    expect(chat.names).not.toContain("list_mcp_resources");
    const sub=await chat.subscribe(id);
    store.assistant.saveAgent({...store.assistant.agent(agent),soul:"Changed"});
    await expect(chat.read(sub)).rejects.toThrow();
  } finally { await chat.finish(); }
});
