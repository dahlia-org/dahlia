import {expect, test} from "bun:test";
import {newDraftAddress} from "../src/contract/chat-draft";
import {chatPlace, remember, resolveDraft, restorableHistory, withoutAgent, type History} from "../src/ui/navigation";
import {availableScopes, currentScope, pageFor} from "../src/ui/search/sidebar-scopes";

test("search scopes follow filters and an explicit choice wins over automatic fallback", () => {
  const query = "開発";
  const all = availableScopes({query}, false);
  expect(all).toEqual(["meetings", "chats", "images", "projects"]);
  for (const filter of [{project: "first"}, {projects: ["first", "second"]}, {from: 0}, {until: 10}]) {
    expect(availableScopes({query, ...filter}, false)).toEqual(["meetings", "chats", "images"]);
  }
  for (const filter of [{favorite: true}, {series: "weekly"}, {tags: ["開発"]}]) {
    expect(availableScopes({query, ...filter}, false)).toEqual(["meetings", "images"]);
  }
  expect(availableScopes({query, trash: true}, false)).toEqual(["meetings"]);
  expect(availableScopes({query}, true)).toEqual(["meetings"]);
  expect(availableScopes({query: "　"}, false)).toEqual(["meetings"]);
  const empty = {items: [], more: false};
  const projects = {items: [{id: "project", name: query, matchText: query}], more: false};
  expect(currentScope(all, undefined, undefined, true)).toBe("meetings");
  expect(currentScope(all, undefined, empty, true)).toBe("chats");
  expect(currentScope(all, undefined, {...empty, projects}, true)).toBe("projects");
  expect(currentScope(all, "images", {...empty, projects}, true)).toBe("images");
  expect(currentScope(["meetings"], "images", empty, true)).toBe("meetings");
  const filter = {offset: 100, imageOffset: 40, projectOffset: 80};
  expect(pageFor("images", filter)?.offset).toBe(40);
  expect(pageFor("projects", filter)?.offset).toBe(80);
  expect(pageFor("meetings", filter)?.offset).toBe(100);
  expect(pageFor("chats", filter)).toBeUndefined();
});

test("navigation can revisit multiple image and speech matches in one meeting without repeating a destination", () => {
  const history: History = {back: [], forward: []};
  const image = {page: "meeting", id: "same", tab: "images", shot: "first"} as const;
  const next = {...image, shot: "second"};
  const transcript = {page: "meeting", id: "same", tab: "text", query: "word"} as const;
  expect(remember(history, image, {...image})).toBe(history);
  const visited = remember(history, image, next);
  expect(visited.back).toEqual([image]);
  expect(remember(visited, next, image, "back")).toEqual({back: [], forward: [next]});
  expect(remember(history, transcript, {...transcript, query: "term"}).back).toEqual([transcript]);
  expect(remember(history, image, transcript).back).toEqual([image]);
});

test("chat search keeps the owner, thread and matching message in the navigation stack",()=>{
  const match={thread:"chat",position:9};
  const empty:History={back:[],forward:[]};
  for (const target of [{id:"meeting"},{id:"",scope:"personal" as const},{id:"agent",scope:"agent" as const}]) {
    const place=chatPlace({target,...match});
    expect(place).toEqual(target.scope ? {page:"ai",agent:target.id || undefined,...match} : {page:"meeting",id:target.id,tab:"chat",...match});
    expect(remember(empty,place,chatPlace({target,...match,position:12})).back).toEqual([place]);
    expect(remember(empty,place,chatPlace({target,...match,thread:"other"})).back).toEqual([place]);
  }
});

test("agent views use file identity for back and forward without adding duplicate visits",()=>{
  const empty:History={back:[],forward:[]};
  const first={page:"ai",agent:"reader",section:"view",path:"work/report.md"} as const;
  const next={...first,path:"views/dashboard.html"};
  expect(remember(empty,first,{...first})).toBe(empty);
  const opened=remember(empty,first,next);
  expect(opened.back).toEqual([first]);
  expect(remember(opened,next,first,"back")).toEqual({back:[],forward:[next]});
  expect(remember(empty,first,{...first,agent:"writer"}).back).toEqual([first]);
  expect(withoutAgent(opened,"reader")).toEqual(empty);
});

test("a view can return to the Agent before the first message, skipping only discarded drafts",async()=>{
  const home={page:"ai",agent:"reader",thread:""} as const;
  const view={page:"ai",agent:"reader",section:"view",path:"views/index.html"} as const;
  const draft={...home,thread:newDraftAddress()};
  const inspected:string[]=[];
  const history=await restorableHistory({back:[view,home,draft],forward:[]},"back",view,async chat=>{
    inspected.push(chat.thread);
    return false;
  });
  expect(inspected).toEqual([draft.thread]);
  expect(history.back.at(-1)).toBe(home);
  expect(remember(history,view,home,"back")).toEqual({back:[view],forward:[view]});
});

test("agent removal forgets only its own destinations in both directions", () => {
  const inbox = {page: "ai", section: "inbox"} as const;
  const kept = {page: "ai", agent: "writer", thread: "report"} as const;
  const history: History = {back: [inbox, {page: "ai", agent: "reader", section: "views"}],
    forward: [{page: "ai", agent: "reader", thread: "draft"}, kept]};
  expect(withoutAgent(history, "reader")).toEqual({back: [inbox], forward: [kept]});
});

test("travel skips discarded drafts and repeat destinations without reading drafts beyond the first live entry",async()=>{
  const current={page:"ai",thread:"current"} as const;
  const kept={page:"ai",thread:newDraftAddress()} as const;
  const gone={page:"meeting",id:"one",tab:"chat",thread:""} as const;
  const visited:string[]=[];
  const history:History={back:[{page:"home"},kept,current,gone],forward:[gone,current]};
  const stack=await restorableHistory(history,"back",current,async chat=>{visited.push(chat.thread);return chat.thread===kept.thread;});
  expect(visited).toEqual(["",kept.thread]);
  expect(stack.back).toEqual([{page:"home"},kept]);
  expect(stack.forward).toBe(history.forward);
  expect(remember(stack,current,kept,"back").back).toEqual([{page:"home"}]);
  expect((await restorableHistory(history,"forward",current,async()=>false)).forward).toEqual([]);
  expect(history.back.length).toBe(4);
  expect(await restorableHistory(history,"back",current,async()=>true)).toBe(history);
});

test("submitting a draft rebinds only its own earlier places in both directions",()=>{
  const meeting={page:"meeting",id:"one",tab:"chat",thread:""} as const;
  const other={...meeting,id:"two"};
  const personal={page:"ai",thread:""} as const;
  const sibling={...meeting,thread:newDraftAddress()};
  const history:History={back:[meeting,other,sibling],forward:[personal,meeting]};
  const saved={...meeting,thread:"saved"};
  expect(resolveDraft(history,{id:"one",thread:""},"saved")).toEqual({back:[saved,other,sibling],forward:[personal,saved]});
  expect(history.back[0]).toBe(meeting);
});

test("agent navigation restores the inbox page that opened a result and distinguishes chat scopes", () => {
  const empty: History = {back: [], forward: []};
  const personal = {page: "ai"} as const;
  const inbox = {page: "ai", section: "inbox", filter: "unread", before: "cursor"} as const;
  const result = {page: "ai", agent: "writer", thread: "report"} as const;
  const history = remember(remember(empty, personal, inbox), inbox, result);
  expect(remember(history, result, inbox, "back")).toEqual({back: [personal], forward: [result]});
  expect(remember(empty, personal, {...personal, section: "chat"})).toBe(empty);
  expect(remember(empty, result, {...result, thread: "other"}).back).toEqual([result]);
  expect(remember(empty, inbox, {...inbox, filter: "all"}).back).toEqual([inbox]);
  expect(remember(empty, inbox, {...inbox, agent: "writer"}).back).toEqual([inbox]);
});

test("navigation preserves back/forward, discards abandoned drafts and bounds history",()=>{
  const empty:History = {back:[],forward:[]};
  const projects = {page:"projects"} as const;
  const meeting = {page:"meeting",id:"1",tab:"summary"} as const;
  expect(remember(empty,projects,{page:"projects"})).toBe(empty);
  expect(remember(empty,{page:"meeting"},projects)).toEqual(empty);
  const history = remember(empty,meeting,projects);
  const back = remember(history,projects,meeting,"back");
  expect(back).toEqual({back:[],forward:[projects]});
  expect(remember(back,meeting,projects,"forward")).toEqual(history);
  expect(remember(back,meeting,{page:"home"}).forward).toEqual([]);
  let long = empty;
  for (let index=0;index<80;index++) long = remember(long,{...meeting,id:String(index)},projects);
  expect(long.back.length).toBe(50);
  expect(long.back[0]).toEqual({...meeting,id:"30"});
});
