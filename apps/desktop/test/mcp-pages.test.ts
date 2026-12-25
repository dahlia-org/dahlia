import { expect, test } from "bun:test";
import { mcpPages } from "../src/main/mcp-pages";
import { ToolReviews } from "../src/main/tool-reviews";
import { toolBridge } from "../src/platform/pi";

const selection={host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"};
const args={url:"https://login.example/consent?scope=read",ticket:"once",message:"Sign in"};

function fixture() {
  const turn=new AbortController();
  const reviews=new ToolReviews(turn.signal,()=>{});
  let checked=0,current=true;
  const opened:string[]=[];
  reviews.policy={mode:()=>"autoReview",validate:()=>{},settings:()=>({model:{provider:"test",model:"review"}})};
  reviews.registerReviewer(async()=>{ checked++; return {decision:"allow"}; });
  const page=mcpPages(selection,reviews,turn.signal,()=>{ if (!current) throw new Error("Changed"); },url=>{opened.push(url);return true;});
  return {page,turn,reviews,opened,checks:()=>checked,change:()=>{current=false;}};
}

test("MCP page consent is manual, bound to one exact URL and distinct from permission to resend",async()=>{
  const {page,turn,reviews,opened,checks}=fixture();
  const {signal}=turn;
  expect(await page("launch",args,signal)).toBe(false);
  expect(await page("finished",args,signal)).toBe(false);
  const request=page("open",args,signal);
  expect(reviews.current).toMatchObject({...selection,kind:"mcpPage",action:"open",url:args.url,message:args.message});
  reviews.decide(reviews.current!.id,true);
  expect(await request).toBe(true);
  expect(opened).toEqual([]);
  expect(await page("launch",{...args,url:"https://other.example/"},signal)).toBe(false);
  expect(await page("launch",args,signal)).toBe(false);
  const approved=page("open",args,signal);
  reviews.decide(reviews.current!.id,true);
  expect(await approved).toBe(true);
  expect(await page("launch",args,signal)).toBe(true);
  expect(await page("launch",args,signal)).toBe(false);
  expect(await page("finished",{...args,ticket:"other"},signal)).toBe(false);
  expect(await page("finished",{...args,url:"https://other.example/"},signal)).toBe(false);
  const retry=page("finished",args,signal);
  expect(reviews.current).toMatchObject({kind:"mcpPage",action:"finished",url:args.url,message:""});
  reviews.decide(reviews.current!.id,false);
  expect(await retry).toBe(false);
  expect(await page("finished",args,signal)).toBe(false);
  expect(opened).toEqual([args.url]);
  expect(checks()).toBe(0);
});

test("a connection change while confirming a page prevents resending",async()=>{
  const {page,turn,reviews,change}=fixture();
  const {signal}=turn;
  const request=page("open",args,signal);
  reviews.decide(reviews.current!.id,true);
  expect(await request).toBe(true);
  expect(await page("launch",args,signal)).toBe(true);
  const retry=page("finished",args,signal);
  change();
  reviews.decide(reviews.current!.id,true);
  await expect(retry).rejects.toThrow("Changed");
});

test("MCP pages reject unsafe addresses, revoked approvals, stale destinations and interrupted turns",async()=>{
  const {page,turn,reviews,opened,change}=fixture();
  const {signal}=turn;
  for (const url of ["file:///tmp/note","javascript:void(0)","http://other.example/","https://user:pass@example.org/","https://login.example/\n",args.url+"a".repeat(8192)]) {
    expect(await page("open",{...args,url},signal)).toBe(false);
  }
  expect(reviews.current).toBeUndefined();
  const request=page("open",{...args,url:"http://127.0.0.1:5555/callback"},signal);
  reviews.decide(reviews.current!.id,false);
  expect(await request).toBe(false);
  const approval=page("open",args,signal);
  reviews.decide(reviews.current!.id,true);
  expect(await approval).toBe(true);
  change();
  await expect(page("launch",args,signal)).rejects.toThrow("Changed");
  turn.abort();
  expect(await page("launch",args,signal)).toBe(false);
  expect(opened).toEqual([]);
});

test("only interactive chat handles page IPC, and cancelling one request withdraws just its own prompt",async()=>{
  const {page,turn,reviews,opened}=fixture();
  const sent:object[]=[];
  const child={send:(reply:object)=>{sent.push(reply);}};
  const message={id:1,name:"open",args,review:"page"};
  const external={...selection,review:async()=>true,page};
  await toolBridge(undefined,turn.signal,external)(message,child);
  expect(sent).toEqual([{id:1,allowed:false}]);
  const bridge=toolBridge(undefined,turn.signal,{...external,interactiveMcp:true});
  const first=bridge({...message,id:2},child);
  const second=bridge({...message,id:3,args:{...args,ticket:"second",message:"Second"}},child);
  expect(reviews.current?.remainingReviews).toBe(1);
  await bridge({...message,id:2,review:"cancelPage"},child);
  await first;
  expect(reviews.current).toMatchObject({kind:"mcpPage",message:"Second"});
  turn.abort();
  await second;
  expect(reviews.current).toBeUndefined();
  expect(sent).toHaveLength(1);
  expect(opened).toEqual([]);
});
