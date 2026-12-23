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
  return {focus,closed:false,show:(reveal:boolean)=>focus.push(reveal),close(){this.closed=true;}};
}

test("a chat is displayed in one window, a search reveals the exact match, and history reclaims only that chat",()=>{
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
  windows.reclaim(saved);
  expect(second.closed).toBe(true);
  expect(windows.select(first,saved)).toBe(true);
  windows.closed(second);
  expect(windows.focus(draft)).toBe(false);
  expect(windows.list()).toEqual([saved]);
  expect(changes).toBe(4);
  expect(()=>windows.location(second)).toThrow();
  expect(first.closed).toBe(false);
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
