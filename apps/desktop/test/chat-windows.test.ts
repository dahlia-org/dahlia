import { expect, test } from "bun:test";
import { ChatWindowIndex } from "../src/main/chat-window-index";
import { revealWindow } from "../src/main/reveal-window";
import { chatLocation, chatPlace } from "../src/ui/navigation";
import { LibraryFixture } from "./fixtures/library";

const personal={id:"",scope:"personal"} as const;

test("revealing an existing window only asks the Dock to restore a minimized window",()=>{
  const calls:string[]=[];
  let minimized=false;
  const view={isMinimized:()=>minimized,unminimize:()=>{minimized=false;calls.push("restore");},show:()=>calls.push("show")};
  revealWindow(view);
  expect(calls).toEqual(["show"]);
  minimized=true;
  revealWindow(view);
  revealWindow(view);
  expect(calls).toEqual(["show","restore","show","show"]);
});

function handle() {
  const focus:boolean[]=[];
  return {focus,closed:false,prepareReclaim:async()=>true,cancelReclaim(){},show:(reveal:boolean)=>focus.push(reveal),close(){this.closed=true;}};
}

test("a chat is displayed in one window, a search reveals the exact match, and history reclaims only that chat",async()=>{
  let changes=0;
  const windows=new ChatWindowIndex<ReturnType<typeof handle>>(()=>changes++);
  const first=handle(),second=handle();
  const saved={...personal,thread:"saved"};
  const draft={...personal,thread:""};
  expect(windows.select(first,draft)).toBe(true);
  expect(windows.select(second,saved)).toBe(true);
  expect(windows.select(first,{...saved,position:7})).toBe(false);
  expect(windows.location(first)).toEqual(draft);
  expect(windows.focus(saved)).toBe(true);
  expect(second.focus).toEqual([true,false]);
  expect(windows.location(second)).toEqual({...saved,position:7});
  await windows.reclaim(saved);
  expect(second.closed).toBe(true);
  expect(windows.select(first,saved)).toBe(true);
  windows.closed(second);
  expect(windows.focus(draft)).toBe(false);
  expect(windows.list()).toEqual([saved]);
  expect(changes).toBe(4);
  expect(()=>windows.location(second)).toThrow();
  expect(first.closed).toBe(false);
});

test("automatic Bot Home has one owner whether detached before or after creation",async()=>{
  for (const before of [true,false]) {
    let home=before ? "" : "home";
    const windows=new ChatWindowIndex<ReturnType<typeof handle>>(()=>{},id=>id==="bot" ? home : "");
    const blank={id:"bot",scope:"agent",thread:""} as const;
    const saved={...blank,thread:"home"},view=handle();
    windows.select(view,blank);
    home="home";
    expect(windows.has(saved)).toBe(true);
    expect(windows.has({...blank,id:"other"})).toBe(false);
    expect(windows.select(handle(),saved)).toBe(false);
    expect(windows.list()).toEqual([saved]);
    expect(windows.focus(blank)).toBe(true);
    await windows.reclaim(blank);
    expect(view.closed).toBe(true);
    expect(windows.has(saved)).toBe(false);
  }
});

test("reclaim keeps the editor on refusal, a late reply for another thread or a failed close",async()=>{
  const windows=new ChatWindowIndex<ReturnType<typeof handle>>(()=>{});
  const view=handle(),address={...personal,thread:"saved"};
  windows.select(view,address);
  view.prepareReclaim=async()=>false;
  await expect(windows.reclaim(address)).rejects.toThrow("チャット");
  expect(view.closed).toBe(false);
  expect(view.focus).toEqual([false]);

  const reply=Promise.withResolvers<boolean>();
  let released=0;
  view.prepareReclaim=()=>reply.promise;
  view.cancelReclaim=()=>{released++;};
  const pending=windows.reclaim(address);
  await expect(windows.reclaim(address)).rejects.toThrow("チャット");
  expect(released).toBe(0);
  const next={...address,thread:"next"};
  windows.select(view,next);
  reply.resolve(true);
  await expect(pending).rejects.toThrow();
  expect(view.closed).toBe(false);
  expect(windows.list()).toEqual([next]);
  expect(released).toBe(1);

  view.close=()=>{throw Error("failed close");};
  await expect(windows.reclaim(next)).rejects.toThrow("failed close");
  expect(released).toBe(2);
  expect(windows.list()).toEqual([next]);
});

test("navigation distinguishes unsent personal, Agent and meeting chats even when their ids overlap",()=>{
  const windows=new ChatWindowIndex<ReturnType<typeof handle>>(()=>{});
  for (const target of [personal,{id:"shared",scope:"agent"} as const,{id:"shared"}]) {
    const place=chatPlace({target,thread:""});
    const location=chatLocation(place)!;
    expect(location).toMatchObject({...target,thread:""});
    expect(windows.select(handle(),location)).toBe(true);
  }
  expect(windows.list()).toHaveLength(3);
  expect(chatLocation({page:"ai",section:"inbox"})).toBeUndefined();
  expect(chatLocation({page:"meeting",id:"shared",thread:"",tab:"notes"})).toBeUndefined();
});

test("only a matching chat and message can be revealed, including archived history",()=>{
  using fixture=new LibraryFixture();
  const {assistant}=fixture.store;
  const thread=assistant.append(personal,undefined,"user","first");
  const position=assistant.conversations(personal,thread).last!;
  const other=assistant.append(personal,undefined,"user","second");
  assistant.update({...personal,thread,archived:true});
  expect(()=>assistant.requireChat({...personal,thread,position})).not.toThrow();
  expect(()=>assistant.requireChat({...personal,thread:""})).not.toThrow();
  expect(()=>assistant.requireChat({...personal,thread:other,position})).toThrow();
  expect(()=>assistant.requireChat({id:"meeting",thread})).toThrow();
  expect(()=>assistant.requireChat({...personal,thread,position:1.5})).toThrow();
});
