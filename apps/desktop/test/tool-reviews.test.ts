import { expect, test } from "bun:test";
import { ToolReviews } from "../src/main/tool-reviews";
import { reviewAction } from "../src/main/chat-approval";

const selection={host:"fixture.cloud.databricks.com",service:"system.ai.google_drive"};
const reviewer={provider:"test",model:"review"};

test("without a review model, auto review asks the user and never calls the reviewer",async()=>{
  const reviews=new ToolReviews(new AbortController().signal,()=>{});
  reviews.policy={mode:()=>"autoReview",settings:()=>undefined,validate:()=>{}};
  let called=false;
  reviews.registerReviewer(async()=>{called=true;return {decision:"allow"};});
  const pending=reviews.external(selection).review("send",{text:"hello"});
  await Bun.sleep(0);
  expect(called).toBe(false);
  const card=reviews.current!;
  if (card.kind!=="external") throw new Error("Missing external confirmation");
  expect(card).toMatchObject({kind:"external",owner:"Pi",fallback:"unconfigured"});
  expect(reviewAction(card)?.input).toMatchObject({...selection,owner:"Pi"});
  reviews.decide(card.id,true);
  expect(await pending).toBe(true);
});

test("reviewer failures and size limits fall back to a single manual decision, not permission",async()=>{
  for (const cause of ["tooLarge","unavailable"] as const) {
    const reviews=new ToolReviews(new AbortController().signal,()=>{});
    reviews.policy={mode:()=>"autoReview",settings:()=>({model:reviewer}),validate:()=>{}};
    reviews.registerReviewer(async()=>{
      if (cause==="unavailable") throw new Error("offline");
      return {decision:"ask",cause};
    });
    const body="あ".repeat(128_001);
    const pending=reviews.external(selection).review("send",{body});
    await Bun.sleep(0);
    const card=reviews.current!;
    if (card.kind!=="external") throw new Error("Missing confirmation");
    expect(card.fallback).toBe(cause);
    expect(JSON.parse(card.arguments)).toEqual({body});
    reviews.decide(card.id,false);
    expect(await pending).toBe(false);
  }
});

test("full access still enforces the display limit and separate consent for sharing agent data",async()=>{
  const controller=new AbortController();
  const reviews=new ToolReviews(controller.signal,()=>{});
  reviews.policy={mode:()=>"fullAccess",settings:()=>undefined,validate:()=>{}};
  const access=reviews.external(selection);
  expect(await access.review("write",{body:"語".repeat(1_400_000)})).toBe(false);
  const read=reviews.ask({kind:"checklist",action:"read",body:"Private",agent:"Tracker",paused:true});
  const card=reviews.current!;
  expect(card.kind).toBe("checklist");
  reviews.decide(card.id,true);
  controller.abort();
  expect(await read).toBe(false);
});

test("pending cards, reviewer calls and worker waits share capacity and all stop even with an unresponsive reviewer",async()=>{
  const controller=new AbortController();
  const reviews=new ToolReviews(controller.signal,()=>{});
  reviews.policy={mode:()=>"autoReview",settings:()=>({model:reviewer}),validate:()=>{}};
  reviews.registerReviewer(()=>new Promise(()=>{}));
  let stopped=false;
  reviews.waiting({title:"Wait"},Date.now()+1000,()=>{stopped=true;});
  expect(reviews.needsDecision).toBe(false);
  const read=reviews.ask({kind:"schedules",schedules:[],agent:"Tracker",paused:true});
  expect(reviews.needsDecision).toBe(false);
  const access=reviews.external(selection);
  const pending=Array.from({length:6},()=>access.review("write",{}));
  expect(reviews.reviewing).toBe(true);
  expect(await access.review("overflow",{})).toBe(false);
  expect(()=>reviews.waiting({title:"overflow"},Date.now(),()=>{})).toThrow();
  controller.abort();
  expect(await read).toBe(false);
  expect(await Promise.all(pending)).toEqual(Array(6).fill(false));
  expect(stopped).toBe(true);
  expect(reviews.reviewing).toBe(false);
  expect(reviews.current).toBeUndefined();
});

test("reviews escape direction controls without confusing a literal escape or editing the action",async()=>{
  const reviews=new ToolReviews(new AbortController().signal,()=>{});
  const args={"a\u200f":"part\u202eone",literal:"part\\u202eone"};
  const outcome=reviews.external(selection).review("write\u2066_note",args);
  const card=reviews.current!;
  if (card.kind!=="external") throw new Error("Missing review");
  expect(card.name).toBe("write\\u2066_note");
  expect(card.arguments).not.toMatch(/\p{Bidi_Control}/u);
  expect(JSON.parse(card.arguments)).toEqual(args);
  expect(args["a\u200f"]).toBe("part\u202eone");
  card.arguments="changed";
  expect(reviews.current).not.toEqual(card);
  reviews.decide(card.id,true);
  expect(await outcome).toBe(true);
  expect(reviews.current).toBeUndefined();
});

test("manual review keeps large actions intact and rejects invalid or oversized requests",async()=>{
  const reviews=new ToolReviews(new AbortController().signal,()=>{});
  const access=reviews.external(selection);
  const body="あ".repeat(128_001);
  const outcome=access.review("write",{body});
  const card=reviews.current!;
  if (card.kind!=="external") throw new Error("Missing review");
  expect(JSON.parse(card.arguments)).toEqual({body});
  reviews.decide(card.id,false);
  expect(await outcome).toBe(false);
  const cycle:Record<string,unknown>={};
  cycle.self=cycle;
  for (const invalid of [cycle,[],null,42,"text",{key:1n},{toJSON:()=>null},{body:"語".repeat(1_400_000)}]) {
    expect(await access.review("write",invalid)).toBe(false);
  }
  expect(await access.review("  ",{})).toBe(false);
  expect(await access.review("a".repeat(257),{})).toBe(false);
  expect(reviews.current).toBeUndefined();
});

test("only eight prompts can wait, interruption dismisses every pending decision",async()=>{
  const controller=new AbortController();
  const reviews=new ToolReviews(controller.signal,()=>{});
  const access=reviews.external(selection);
  const pending=Array.from({length:8},(_,index)=>access.review("write",{index}));
  expect(reviews.current?.remainingReviews).toBe(7);
  expect(await access.review("write",{})).toBe(false);
  const first=reviews.current!;
  controller.abort();
  expect(await Promise.all(pending)).toEqual(Array(8).fill(false));
  expect(reviews.current).toBeUndefined();
  expect(()=>reviews.decide(first.id,true)).toThrow();
  expect(await access.review("late",{})).toBe(false);
});

test("schedule review keeps calendar filters local without changing the edit snapshot",()=>{
  const draft={trigger:"calendar" as const,minutes:0,prompt:"Prepare",calendar:{eventAt:"start" as const,acceptedOnly:false,
    conditions:[{field:"participant" as const,operator:"contains" as const,value:"private@example.org"}]}};
  const previous={...structuredClone(draft),id:"a",agent:"bot",due:null,enabled:true};
  const review=reviewAction({kind:"schedule",action:"pause",agent:"bot",paused:false,draft,previous});
  expect(review?.input).toMatchObject({draft:{calendar:{eventAt:"start"}},previous:{id:"a"}});
  expect(JSON.stringify(review)).not.toContain("private@example.org");
  expect(previous.calendar.conditions).toHaveLength(1);
  expect(draft.calendar.conditions).toHaveLength(1);
});
