import { automationDefaults } from "./fixtures/automations";
import { initialRule } from "../src/contract/intake";
import { reviewDisclosures } from "./fixtures/review-disclosures";
import type { ToolReview } from "../src/contract/tool-review";
import { beforeAll, test, expect } from "bun:test";
import { Window, type HTMLElement, type HTMLAnchorElement, type HTMLInputElement, type HTMLSelectElement, type HTMLButtonElement, type HTMLTextAreaElement, type HTMLDetailsElement } from "happy-dom";
import { build } from "vite";
import { ChatDrafts } from "../src/main/chat-drafts";
import { updateQueue } from "../src/main/outbox-actions";
import { outboxImage, outboxView } from "../src/main/outbox-view";
import { chatKey, type ChatQueue, type OutboxCommand } from "../src/contract/chat-queue";
import { defaultRecording, recordingSetup } from "../src/contract/recording-preferences";
import { defaultPreferences } from "../src/contract/preferences";
import type { CanvasWindowSource } from "../src/contract/canvas-link";
import type { LibraryUpdate } from "../src/contract/library-page";
import type * as Fixture from "./fixtures/windows";

import { buildFixture, fixture, reactModule } from "./fixtures/solid-dom";

beforeAll(buildFixture,15000);

test("the Solid window keeps its iframe, ignores old replies and retries a failed read",async()=>{
  const window = new Window();
  const {document} = window;
  const {mount,flush,setLanguage} = fixture(window);
  const requests:PromiseWithResolvers<CanvasWindowSource>[] = [];
  let refresh = ()=>{};
  const dispose = mount({listen:fn=>{refresh=fn;},api:{
    source:()=>{const request = Promise.withResolvers<CanvasWindowSource>();requests.push(request);return request.promise;},
    copyCanvasLink:async()=>{},openViewLink:async()=>{},
  }});
  async function settle() {await Promise.resolve();flush();}
  try {
    refresh();
    requests[1]!.resolve({title:"new",body:null});
    await settle();
    requests[0]!.resolve({title:"old",body:"stale"});
    await settle();
    expect(document.querySelector(".canvas-window-title")?.textContent).toBe("new");
    setLanguage("en");
    flush();
    expect(document.body.textContent).toContain("No canvas yet");
    refresh();
    requests[2]!.resolve({title:"chart",body:"one"});
    await settle();
    const frame = document.querySelector("iframe");
    expect(frame).toBeTruthy();
    refresh();
    requests[3]!.resolve({title:"renamed",body:"two"});
    await settle();
    expect(document.querySelector("iframe")).toBe(frame);
    refresh();
    requests[4]!.reject(new Error("offline"));
    await settle();
    expect(document.body.textContent).toContain("offline");
    document.querySelector("button")!.click();
    requests[5]!.resolve({title:"retry",body:null});
    await settle();
    expect(document.querySelector(".canvas-window-title")?.textContent).toBe("retry");
    expect(document.querySelector("[role=alert]")).toBeNull();
  } finally {
    dispose();
    await window.happyDOM.close();
  }
},15000);

test("a covered window can search, coalesces refreshes, repairs gaps and drops late replies",async()=>{
  const window = new Window();
  Object.defineProperty(window.document,"hidden",{value:true,configurable:true});
  const {subscribeLibraryPage} = fixture(window);
  const replies:PromiseWithResolvers<LibraryUpdate|null>[] = [];
  const versions:number[] = [];
  const displayed:string[] = [];
  const failures:unknown[] = [];
  let released = 0;
  const changes = new EventTarget();
  let token = "";
  const reader = subscribeLibraryPage({
    readLibraryPage:request=>{
      token = request.token;
      versions.push(request.version);
      const reply = Promise.withResolvers<LibraryUpdate|null>();
      replies.push(reply);
      return reply.promise;
    },
    releaseLibraryPage:async()=>{released++;},
  },changes,"search",{query:"訪問"},page=>displayed.push(page.items[0]!.title),reason=>failures.push(reason));
  const snapshot = (title:string,version:number)=>({version,snapshot:{items:[{id:"a",title,created:1}],more:false}});
  try {
    for (let i=0;i<100;i++) changes.dispatchEvent(new Event("library:"+token));
    expect(versions).toEqual([0]);
    replies[0]!.resolve(snapshot("初回",1));
    await Bun.sleep(0);
    expect(versions).toEqual([0,1]);
    replies[1]!.resolve({base:2,version:3});
    await Bun.sleep(0);
    expect(versions).toEqual([0,1,0]);
    replies[2]!.resolve(snapshot("再読",4));
    await Bun.sleep(0);
    reader.refresh();
    replies[3]!.resolve({base:3,version:4});
    await Bun.sleep(0);
    window.dispatchEvent(new window.Event("focus"));
    replies[4]!.reject(new Error("interrupted"));
    await Bun.sleep(0);
    expect(failures).toHaveLength(1);
    window.dispatchEvent(new window.Event("focus"));
    expect(versions).toEqual([0,1,0,4,4,0]);
    reader.close();
    replies[5]!.resolve(snapshot("遅着",5));
    await Bun.sleep(0);
    window.dispatchEvent(new window.Event("focus"));
    expect(released).toBe(1);
    expect(versions).toHaveLength(6);
    expect(displayed).toEqual(["初回","再読"]);
  } finally {
    if (!released) reader.close();
    await window.happyDOM.close();
  }
});

test("Agent documents preserve GFM, never embed remote images and follow scoped links",async()=>{
  const window = new Window();
  const {document} = window;
  const {mountAgent,flush,setLanguage} = fixture(window);
  const links:string[] = [];
  const copies:string[] = [];
  const body = [
    "# 資料", "", "| 見出し |", "| --- |", "| 予算 |", "", "- [x] 確認", "",
    "~~~ts", "const foo = 1", "~~~", "", "脚注[^1]", "", "[^1]: 出典", "",
    "![画像](https://example.org/image.jpg) [次へ](next.html)", "",
    '<img src="https://example.org/leak" onerror="alert(1)">', "", "[unsafe](javascript:alert%281%29)",
  ].join("\n");
  const dispose = mountAgent({id:"agent",path:"views/index.md",standalone:true,api:{
    agentFile:async({path})=>({body:path.endsWith(".md") ? body : "<p>HTML</p>",version:"1"}),
    copyAgentLink:async({path})=>{copies.push(path!);},
    openViewLink:async({href})=>{links.push(href);},
  }});
  async function settle() {flush();await Bun.sleep(0);flush();}
  try {
    await settle();
    expect(document.querySelector<HTMLButtonElement>(".agent-document .toolbar button")?.disabled).toBe(true);
    expect(document.querySelector(".chat-markdown-table td")?.textContent).toBe("予算");
    expect(document.querySelector("input[data-slot=markdown-checkbox]:checked:disabled")).toBeTruthy();
    expect(document.querySelector("pre code.language-ts")?.textContent).toContain("const foo");
    expect(document.querySelector("section.footnotes")?.textContent).toContain("出典");
    const ref = document.querySelector<HTMLAnchorElement>("sup a")!;
    ref.click();
    expect(document.activeElement===document.querySelector("section.footnotes li")).toBeTrue();
    document.querySelector<HTMLAnchorElement>("section.footnotes a")!.click();
    expect(document.activeElement===ref).toBeTrue();
    expect(document.querySelector(".agent-document small")?.textContent).toBe("views/index.md");
    expect(document.querySelector('img,script,[onerror],a[href^="javascript:"]')).toBeNull();
    document.querySelector<HTMLAnchorElement>('a[href="https://example.org/image.jpg"]')!.click();
    expect(links).toEqual(["https://example.org/image.jpg"]);
    document.querySelector<HTMLAnchorElement>('a[href="next.html"]')!.click();
    await settle();
    const frame = document.querySelector("iframe")!;
    expect(frame.getAttribute("sandbox")).toBe("allow-same-origin");
    expect(frame.getAttribute("srcdoc")).toContain("default-src 'none'");
    document.querySelector<HTMLButtonElement>(".agent-link")!.click();
    await settle();
    expect(copies).toEqual(["views/next.html"]);
    setLanguage("en");
    flush();
    expect(document.querySelector("button")!.textContent).toBe("Back");
    document.querySelector("button")!.click();
    await settle();
    expect(document.querySelector(".chat-markdown h1")?.textContent).toBe("資料");
  } finally {
    dispose();
    await window.happyDOM.close();
  }
});

test("Agent document errors follow the current language and ignore late links and reads after going back",async()=>{
  const window=new Window();
  const {document}=window;
  const {mountAgent,flush,setLanguage}=fixture(window);
  const external=Promise.withResolvers<void>();
  const slow=Promise.withResolvers<{body:string;version:string}>();
  const missing="表示用ファイルがありません。ホームにファイルを用意してください。";
  const dispose=mountAgent({id:"agent",path:"views/start.md",standalone:true,api:{
    agentFile:async({path})=>{
      if (path==="views/slow.md") return slow.promise;
      if (path==="views/missing.md") throw Error(missing);
      return {body:"[External](https://example.org) [Slow](slow.md) [Missing](missing.md)",version:"1"};
    },
    copyAgentLink:async()=>{},openViewLink:()=>external.promise,
  }});
  const settle=async()=>{flush();await Bun.sleep(0);flush();};
  const click=async(selector:string)=>{document.querySelector<HTMLElement>(selector)!.click();await settle();};
  const back=".agent-document .toolbar button";
  const error=()=>document.querySelector('[role="alert"]')?.textContent;
  try {
    await settle();
    await click('a[href="missing.md"]');
    expect(error()).toBe(missing);
    setLanguage("en");await settle();
    expect(error()).toBe("File not found. Add the file to the bot’s home folder.");
    await click(back);
    await click('a[href="slow.md"]');
    await click(back);
    slow.resolve({body:"Unrelated document",version:"2"});await settle();
    expect(document.querySelector(".chat-markdown")?.textContent).toContain("External");
    await click('a[href^="https:"]');
    await click('a[href="missing.md"]');
    await click(back);
    external.reject(Error("リンクを開けません。"));await settle();
    expect(error()).toBeUndefined();
    await click('a[href^="https:"]');
    expect(error()).toBe("Unable to open this link.");
  } finally {dispose();await window.happyDOM.close();}
});

test("the Bun application bundle excludes React",async()=>{
  const result=await Bun.build({entrypoints:[import.meta.dir+"/../src/main/index.ts"],target:"bun",metafile:true});
  const modules=Object.keys(result.metafile!.inputs);
  expect(modules.some(id=>id.endsWith("platform/summary-drive.ts"))).toBe(true);
  expect(modules.filter(id=>reactModule.test(id))).toEqual([]);
});

for (const mode of ["production","watch"]) test("all WebViews and lazy chunks exclude React in "+mode, async()=>{
  const result = await build({mode,logLevel:"error",build:{write:false}});
  const output = (Array.isArray(result) ? result : [result]).flatMap(bundle=>"output" in bundle ? bundle.output : []);
  const chunks = new Map(output.filter(item=>item.type==="chunk").map(chunk=>[chunk.fileName,chunk]));
  for (const name of ["agent","canvas","index","chat","canvas-surface"]) {
    const surface=name==="canvas-surface";
    expect(output.some(file=>file.fileName===(surface ? "canvas/" : "")+name+".html")).toBe(true);
    const entry = surface ? chunks.get("canvas/canvas-surface.js") : [...chunks.values()].find(chunk=>chunk.isEntry && chunk.name===name);
    if (!entry) throw new Error("Missing renderer "+name);
    const files = new Set([entry.fileName]);
    const modules:string[] = [];
    for (const file of files) {
      const chunk = chunks.get(file);
      if (!chunk) continue;
      modules.push(...Object.keys(chunk.modules));
      for (const dependency of [...chunk.imports,...chunk.dynamicImports]) files.add(dependency);
    }
    expect(modules.some(id=>/node_modules\/(solid-js|@solidjs\/web)\//.test(id)),name).toBe(!surface);
    expect(modules.filter(id=>reactModule.test(id)),name).toEqual([]);
  }
},30000);

test("Solid tabs and popovers skip disabled controls and restore focus",()=>{
  const window = new Window();
  const {document} = window;
  const {mountControls,flush} = fixture(window);
  const dispose = mountControls();
  function press(key:string) {
    document.activeElement!.dispatchEvent(new window.KeyboardEvent("keydown",{key,bubbles:true,cancelable:true}));
    flush();
  }
  try {
    const buttons = document.querySelectorAll<HTMLButtonElement>('[role="tab"]');
    buttons[0]!.focus();
    press("ArrowLeft");
    expect(document.activeElement===buttons[2]).toBe(true);
    expect(buttons[2]!.getAttribute("aria-selected")).toBe("true");
    expect(document.querySelector('[role="tabpanel"]:not([hidden])')?.textContent).toBe("c panel");
    press("Home");
    expect(document.activeElement===buttons[0]).toBe(true);
    const panel = document.querySelector('[role="menu"]')!;
    let closed = 0;
    Object.assign(panel,{hidePopover(){closed++;}});
    const items = panel.querySelectorAll<HTMLButtonElement>("button");
    items[0]!.focus();
    press("ArrowDown");
    expect(document.activeElement===items[2]).toBe(true);
    press("Escape");
    expect(document.activeElement===document.querySelector('[aria-haspopup="menu"]')).toBe(true);
    expect(closed).toBe(1);
    items[2]!.click();
    flush();
    expect(items[2]!.getAttribute("aria-checked")).toBe("true");
    expect(closed).toBe(2);
  } finally {dispose();window.close();}
});

test("footnotes focus the cited text and return to the exact reference in the same message",()=>{
  const window = new Window();
  const {document} = window;
  const {mountMarkdown} = fixture(window);
  const content = "前半[^資料]と後半[^資料]\n\n[^資料]: 会議の記録";
  const first = mountMarkdown({content});
  const second = mountMarkdown({content});
  try {
    const message = document.querySelectorAll(".chat-markdown")[1]!;
    const refs = message.querySelectorAll<HTMLAnchorElement>("sup a");
    const backs = message.querySelectorAll<HTMLAnchorElement>("section.footnotes a");
    expect(refs).toHaveLength(2);
    for (const i of [1,0]) {
      refs[i]!.click();
      expect(document.activeElement===message.querySelector("section.footnotes li")).toBeTrue();
      backs[i]!.click();
      expect(document.activeElement===refs[i]).toBeTrue();
    }
    expect(window.location.hash).toBe("");
  } finally {second();first();window.close();}
});

test("custom Markdown routes keep unsafe schemes and network images out of the view",()=>{
  const window = new Window();
  const {document} = window;
  const {mountMarkdown} = fixture(window);
  let opened = 0;
  const dispose = mountMarkdown({
    content:"[open](dahlia://allowed) [bad](javascript:foo) ![bad](data:text/html,bad) ![local](attachment:1) ![net](https://example.org/img)\n\n~~~ts\nconst ok = 1\n~~~",
    localLink:href=>href==="dahlia://allowed" ? ()=>opened++ : undefined,
    localImage:url=>url==="attachment:1" ? document.createElement("i") as unknown as Node : undefined,
    renderCodeBlock:({code,language})=>language+" "+code,
  });
  try {
    document.querySelector<HTMLAnchorElement>("a")!.click();
    expect(opened).toBe(1);
    expect(document.querySelectorAll("a[href]").length).toBe(2);
    expect(document.querySelector("img")).toBeNull();
    expect(document.querySelector("i")).toBeTruthy();
    expect(document.body.textContent).toContain("ts const ok = 1");
  } finally {dispose();window.close();}
});

type ChatProps=Parameters<typeof Fixture.mountChat>[0];
type ChatAPI=ChatProps["api"];
type Conversation=Awaited<ReturnType<ChatAPI["conversations"]>>;

function conversation(thread:string):Conversation {
  return {
    threads:["a","b"].map(id=>({id,title:"thread "+id,archived:false})),
    messages:[{role:"user",body:"question "+thread,created:1},{role:"assistant",body:"~~~ts\nanswer "+thread+"\n~~~",created:2}],
    running:false,approval:"ask",defaultModel:{provider:"test",model:"chat"},accountRevision:7,
  };
}

function chatDefaults():Omit<ChatAPI,"windowChat"|"showMain"|"selectWindowChat"|"copyChatText"> {
  return {
    conversations:async input=>conversation(input.thread!),
    refreshChat:async input=>({page:conversation(input.thread),threads:[],atCapacity:false}),
    chatDraftMarkers:async()=>[],chatDraft:async()=>({images:[],references:[]}),changeChatDraft:async()=>{},
    saveAgentModels:async({id})=>id,models:async()=>[{provider:"test",model:"chat",levels:["low","high"]}],
    chatOutbox:async()=>({queue:{items:[]}}),changeOutbox:async()=>{},
    mySkills:async()=>[],pluginCommands:async()=>[],pluginText:async()=>"",saveSkill:async()=>{},learn:async()=>{throw Error("unexpected learn");},
    search:async()=>({items:[],more:false}),searchChats:async()=>({items:[],more:false}),
    chatImage:async()=>"",outboxImage:async()=>"",previewReference:async()=>{throw Error("unavailable");},
    autoReviewConfig:async()=>({reviewModel:"",reviewProvider:"",triageHost:""}),saveAutoReview:async()=>{},
    gateways:async()=>[],openGatewaySettings:async()=>true,
    cancelGreeting:async()=>{},updateThread:async()=>{},placeThreads:async()=>[],changeTask:async()=>{},resolveTask:async()=>{},moveWorker:async()=>{},delegationPage:async()=>({items:[]}),delegationDetails:async()=>{throw Error("unknown task");},
    delegationResult:async()=>"",stopDelegation:async()=>{},
    incomingRunPage:async()=>({items:[]}),noticeWorkPage:async()=>({items:[]}),openRelated:async()=>{},stopThreadRun:async()=>{},
    chatOperations:async()=>({items:[]}),chatProgress:async()=>null,markChatRead:async()=>{},sendChat:async()=>"",retryChat:async()=>"",
    interrupt:async()=>{},setChatApproval:async()=>{},reviewTool:async()=>{},showCanvas:async()=>{},openAgentLink:async()=>{},
  };
}

function chatHarness(overrides:Partial<ChatAPI>={},storage?:Window["localStorage"]) {
  const window=new Window();
  const {document}=window;
  const changes=new EventTarget();
  Object.assign(window.HTMLElement.prototype,{hidePopover(){}});
  const {mountChat,flush,setLanguage}=fixture(window,storage);
  setLanguage("ja");
  const copies:string[]=[],destinations:string[]=[];
  const target={id:"meeting"};
  let thread="a",meeting="First";
  const api:ChatAPI={
    windowChat:async()=>({workspace:"workspace",location:{...target,thread},configured:true,meeting}),
    showMain:async({view})=>{destinations.push(view);},
    selectWindowChat:async input=>{thread=input.thread;return true;},
    ...chatDefaults(),sendChat:async()=>thread,retryChat:async()=>thread,
    copyChatText:async({text})=>{copies.push(text);},...overrides,
  };
  const dispose=mountChat({api,changes});
  const settle=async()=>{for (let i=0;i<8;i++) {await Promise.resolve();flush();}};
  const notify=(kind:string)=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind,target,thread}}));
  function switchTo(next:string,label=meeting) {thread=next;meeting=label;notify("chatWindows");}
  const type=(text:string)=>{
    const field=document.querySelector("textarea")!;
    field.focus();
    field.value=text;
    field.dispatchEvent(new window.Event("input",{bubbles:true}));
    flush();
  };
  return {window,document,copies,destinations,dispose,settle,notify,switchTo,type,changes,setLanguage};
}

test("detached chat preserves the editor and message DOM across typing and title changes, blocks duplicate Enter",async()=>{
  const sends:Parameters<ChatAPI["sendChat"]>[0][]=[];
  const pending=Promise.withResolvers<string>();
  const {window,document,settle,dispose,switchTo,type,copies,destinations}=chatHarness({
    sendChat:question=>{sends.push(question);return pending.promise;},
  });
  try {
    await settle();
    const message=document.querySelector(".chat-code code");
    expect(message?.textContent).toContain("answer a");
    document.querySelector<HTMLButtonElement>(".chat-code .chat-copy")!.click();
    await settle();
    expect(copies).toEqual(["answer a"]);
    const log=document.querySelector('[role="log"]')!;
    log.scrollTop=87;
    type("現地でメモ");
    switchTo("a","Updated");
    await settle();
    expect(document.body.textContent).toContain("Updated");
    expect(document.querySelector(".chat-code code")===message).toBe(true);
    expect(document.querySelector("textarea")===document.activeElement).toBe(true);
    expect(log.scrollTop).toBe(87);
    expect(JSON.parse(window.localStorage.getItem("chat:meeting:meeting:a:draft")!).prompt).toBe("現地でメモ");
    const enter=(options:object={})=>document.querySelector("textarea")!.dispatchEvent(
      new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true,cancelable:true,...options}));
    enter({isComposing:true});enter({shiftKey:true});enter({repeat:true});
    expect(sends).toHaveLength(0);
    enter();enter();
    expect(sends).toHaveLength(1);
    expect(sends[0]).toMatchObject({prompt:"現地でメモ",thread:"a",expected:{provider:"test",model:"chat",accountRevision:7}});
    pending.resolve("a");
    await settle();
    expect(document.querySelector("textarea")?.value).toBe("");
    expect(window.localStorage.getItem("chat:meeting:meeting:a:draft")).toBeNull();
    Array.from(document.querySelectorAll<HTMLButtonElement>(".thread-bar button")).at(-1)!.click();
    await settle();
    expect(destinations).toEqual(["chat"]);
  } finally {dispose();await window.happyDOM.close();}
});

test("chat drops a stale thread update, resumes the right draft and stops watching after disposal",async()=>{
  const pending=Promise.withResolvers<Awaited<ReturnType<ChatAPI["refreshChat"]>>>();
  const reads:string[]=[];
  const {window,document,settle,dispose,switchTo,notify,type}=chatHarness({
    refreshChat:input=>{reads.push(input.thread);return pending.promise;},
  });
  try {
    await settle();
    type("keep a");
    notify("conversation");
    switchTo("b");
    await settle();
    expect(document.querySelector("textarea")?.value).toBe("");
    type("keep b");
    pending.resolve({page:conversation("late"),threads:[],atCapacity:false});
    await settle();
    expect(document.body.textContent).toContain("answer b");
    expect(document.body.textContent).not.toContain("late");
    switchTo("a");
    await settle();
    expect(document.querySelector("textarea")?.value).toBe("keep a");
  } finally {dispose();notify("conversation");await window.happyDOM.close();}
  expect(reads).toEqual(["a"]);
});

test("a live reply advances its cursor, pauses the queue before interrupt, and releases its timer",async()=>{
  const calls:string[]=[];
  const {window,document,settle,dispose}=chatHarness({
    conversations:async()=>({...conversation("a"),running:true,runId:"run",activeThread:"a"}),
    chatProgress:async({cursor})=>{
      calls.push("read "+(cursor?.offset ?? 0));
      return {attempt:"run",offset:cursor?.offset ?? 0,text:cursor ? "です" : "応答",more:!cursor};
    },
    chatOutbox:async()=>({queue:{items:[{id:"queued",request:{id:"meeting",thread:"a",prompt:"next",expected:{provider:"test",model:"chat"}}}]}}),
    changeOutbox:async({command})=>{calls.push(command.action);},
    interrupt:async({runId})=>{calls.push("stop "+runId);},
  });
  try {
    await settle();
    await Bun.sleep(15);
    await settle();
    expect(document.querySelector(".chat-partial")?.textContent).toBe("応答です");
    Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(button=>button.textContent==="中止")!.click();
    await settle();
  } finally {dispose();await window.happyDOM.close();}
  await Bun.sleep(260);
  expect(calls).toEqual(["read 0","read 2","pause","stop run"]);
});

test("protected recovery survives a storage reconnect and clears after sending without replacing the original",async()=>{
  const storage=new Window().localStorage,key="chat:meeting:meeting:a:draft";
  const original=JSON.stringify({prompt:"original",fresh:true});
  storage.setItem(key,original);
  const drafts=new ChatDrafts(()=>"",()=>{});
  let offline=true;
  const proxy=new Proxy(storage,{get(target,name){
    if (name==="getItem") return (id:string)=>{if (offline && id===key) throw Error("denied");return target.getItem(id);};
    return Reflect.get(target,name);
  }});
  const open=()=>chatHarness({chatDraft:async input=>drafts.requests.chatDraft(input),
    changeChatDraft:async input=>drafts.requests.changeChatDraft(input)},proxy);
  let view=open();
  try {
    await view.settle();view.type("temporary");await view.settle();
    expect(drafts.pending).toBe(true);
    view.dispose();offline=false;view=open();await view.settle();
    expect(view.document.querySelector("textarea")?.value).toBe("temporary");
    view.type("next");await view.settle();
    expect(storage.getItem(key)).toBe(original);
    await chatControls(view).click(".composer-send");
    expect(drafts.pending).toBe(false);
    expect(storage.getItem(key)).toBe(original);
    expect((await drafts.requests.chatDraft({id:"meeting",thread:"a"})).recovery).toBeUndefined();
  } finally {view.dispose();}
});

test("automatic Home takes over Bot delivery while keeping the blank editor and attachments",async()=>{
  let home="";
  const sent:unknown[]=[],changes:unknown[]=[];
  const data=(thread:string)=>({...conversation(thread),messages:thread ? conversation(thread).messages : [],agentThread:home});
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{scope:"agent",id:"bot",thread:""},configured:true,
      agent:{id:"bot",name:"Akari",soul:"# Name",memory:"",dreaming:false,revision:1,paused:false,skills:[],workerDenied:[]}}),
    conversations:async input=>data(input.thread ?? ""),
    refreshChat:async input=>({page:data(input.thread),threads:data(input.thread).threads,agentThread:home,atCapacity:false}),
    chatDraft:async input=>({images:!input.thread && !changes.length ? ["AA=="] : [],references:[]}),
    changeChatDraft:async input=>{changes.push(input);},
    sendChat:async input=>{sent.push(input);return "a";},
  });
  try {
    await view.settle();view.type("test");await view.settle();
    home="a";
    view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"conversation",target:{scope:"agent",id:"bot"},thread:home}}));
    await view.settle();await view.settle();
    expect(view.document.body.textContent).toContain("answer a");
    expect(view.document.querySelector("[data-chat-key]")?.getAttribute("data-chat-key")).toBe(chatKey({scope:"agent",id:"bot",thread:home}));
    expect(view.document.querySelector("textarea")?.value).toBe("test");
    await chatControls(view).click(".composer-send");
    expect(sent).toMatchObject([{thread:"a",prompt:"test",images:{jpegs:["AA=="]}}]);
    expect(changes).toMatchObject([{thread:"",change:{action:"clear"}}]);
  } finally {view.dispose();}
});

test("reopened Bot Home recovers blank text or attachments and leaves worker drafts separate",async()=>{
  for (const attached of [false,true]) {
    const storage=new Window().localStorage;
    if (!attached) storage.setItem("chat:agent:bot::draft",JSON.stringify({prompt:"saved",fresh:false}));
    storage.setItem("chat:agent:bot:b:draft",JSON.stringify({prompt:"other",fresh:false}));
    for (const thread of ["a","b"]) {
      const location={scope:"agent",id:"bot",thread} as const;
      const view=chatHarness({
        windowChat:async()=>({workspace:"workspace",location,configured:true}),
        conversations:async()=>({...conversation(thread),agentThread:"a",
          messages:[{role:"user",body:"hello",created:1,agentTurn:"greeting"}]}),
        chatDraftMarkers:async()=>attached ? [{thread:"",attached:true}] : [],
        chatDraft:async input=>({images:attached && !input.thread ? ["AA=="] : [],references:[]}),
      },storage);
      try {
        await view.settle();
        expect(view.document.querySelector("textarea")?.value).toBe(thread==="b" ? "other" : attached ? "" : "saved");
        expect(!!view.document.querySelector('[aria-label="画像 1 を外す"]')).toBe(attached && thread==="a");
        expect(view.document.querySelectorAll("article .steer-label").length).toBe(1);
      } finally {view.dispose();}
    }
  }
});

test("unreadable blank storage cannot hide existing Bot Home attachments",async()=>{
  const storage=new Proxy(new Window().localStorage,{get(target,name){
    if (name==="getItem") return ()=>{throw Error("offline");};
    return Reflect.get(target,name);
  }});
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{scope:"agent",id:"bot",thread:"a"},configured:true}),
    conversations:async()=>({...conversation("a"),agentThread:"a"}),
    chatDraft:async input=>({images:input.thread==="a" ? ["AA=="] : [],references:[]}),
  },storage);
  try {
    await view.settle();
    expect(!!view.document.querySelector('[aria-label="画像 1 を外す"]')).toBe(true);
    expect(view.document.body.textContent).toContain("下書きを読み込めません");
  } finally {view.dispose();}
});

test("unreadable local text keeps attachments and saves edits separately until confirmed",async()=>{
  const storage=new Window().localStorage,key="chat:meeting:meeting:a:draft";
  storage.setItem(key,"{broken");
  const edits:unknown[]=[];
  const view=chatHarness({chatDraft:async()=>({images:["AA=="],references:[]}),
    changeChatDraft:async({change})=>{edits.push(change);}},storage);
  try {
    await view.settle();
    expect(view.document.body.textContent).toContain("下書きを読み込めません");
    expect(view.document.querySelector("textarea")?.disabled).toBe(false);
    expect(view.document.querySelector('[aria-label="画像 1 を外す"]')).toBeTruthy();
    view.type("新しい質問");await view.settle();
    expect(storage.getItem(key)).toBe("{broken");
    expect(edits).toEqual([{action:"recovery",text:{prompt:"新しい質問",fresh:false,protectOriginal:true}}]);
    const {click}=chatControls(view);
    await click(".draft-read-error button:last-of-type");
    await click(".draft-read-error dialog .actions button:first-child");
    expect(storage.getItem(key)).toBe("{broken");
    await click(".draft-read-error button:last-of-type");
    await click(".draft-read-error dialog .actions button:last-child");
    expect(JSON.parse(storage.getItem(key)!)).toEqual({prompt:"新しい質問",fresh:false});
    expect(edits.at(-1)).toEqual({action:"recovery",text:null});
  } finally {view.dispose();}
});

test("unreadable storage can retry text restoration without remounting the chat",async()=>{
  const storage=new Window().localStorage,key="chat:meeting:meeting:a:draft";
  storage.setItem(key,JSON.stringify({prompt:"復元",fresh:true}));
  let offline=true;
  const view=chatHarness({},new Proxy(storage,{get(target,name){
    if (name==="getItem") return (id:string)=>{if (offline && id===key) throw Error("denied");return target.getItem(id);};
    return Reflect.get(target,name);
  }}));
  try {
    await view.settle();
    expect(view.document.querySelector("textarea")?.disabled).toBe(false);
    offline=false;
    await chatControls(view).click(".draft-read-error button");
    expect(view.document.querySelector("textarea")?.value).toBe("復元");
    expect(view.document.body.textContent).not.toContain("下書きを読み込めません");
  } finally {view.dispose();}
});

test("model-only new drafts can discard the choice without clearing text or attachments",async()=>{
  const edits:unknown[]=[];
  const view=chatHarness({chatDraft:async()=>({images:[],references:[],choice:edits.length ? null : {provider:"test",model:"chat"}}),
    changeChatDraft:async({change})=>{edits.push(change);}});
  const discard=()=>Array.from(view.document.querySelectorAll<HTMLButtonElement>(".chat-options button")).find(b=>b.textContent==="下書きを破棄");
  try {
    await view.settle();expect(discard()).toBeUndefined();
    view.switchTo("draft:"+crypto.randomUUID());await view.settle();
    expect(discard()).toBeTruthy();
    view.type("keep");await view.settle();expect(discard()).toBeUndefined();
    view.type("");await view.settle();discard()!.click();await view.settle();
    expect(edits).toEqual([{action:"model",choice:null}]);
    expect(discard()).toBeUndefined();
  } finally {view.dispose();}
});

test("Solid chat restores the recovery draft, keeps it on failed submission and retries with its model",async()=>{
  const sent:Parameters<ChatAPI["sendChat"]>[0][]=[];
  const edits:Parameters<ChatAPI["changeChatDraft"]>[0]["change"][]=[];
  const {document,window,settle,dispose}=chatHarness({
    chatDraft:async()=>({images:["AA=="],references:[],choice:{provider:"test",model:"chat",thinking:"high"},
      recovery:{prompt:"復旧した質問",fresh:true}}),
    changeChatDraft:async({change})=>{edits.push(change);},
    sendChat:async input=>{sent.push(input);if (sent.length===1) throw Error("offline");return "a";},
  });
  try {
    await settle();
    const field=document.querySelector("textarea")!;
    expect(field.value).toBe("復旧した質問");
    const enter=()=>field.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    enter();
    await settle();
    expect(document.querySelector('[role="alert"]')).toBeTruthy();
    expect(field.value).toBe("復旧した質問");
    expect(edits).toHaveLength(0);
    enter();
    await settle();
    expect(sent).toHaveLength(2);
    expect(sent[1]).toMatchObject({freshSession:true,choice:{thinking:"high"},images:{provider:"test",model:"chat",jpegs:["AA=="]}});
    expect(edits).toEqual([{action:"recovery",text:null},{action:"clear"}]);
  } finally {dispose();await window.happyDOM.close();}
});

test("Solid chat denies only the pending review and never sends through a pending decision",async()=>{
  const decisions:Parameters<ChatAPI["reviewTool"]>[0][]=[];
  let sends=0;
  const {document,window,settle,dispose,type}=chatHarness({
    conversations:async()=>({...conversation("a"),review:{id:"review",kind:"external",owner:"Pi",host:"example.invalid",service:"test",name:"lookup",arguments:"{}"}}),
    reviewTool:async input=>{decisions.push(input);},
    sendChat:async()=>{sends++;return "a";},
  });
  try {
    await settle();
    type("keep");
    document.querySelector("textarea")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    const deny=Array.from(document.querySelectorAll<HTMLButtonElement>("button")).find(button=>button.textContent==="拒否")!;
    deny.click();deny.click();
    await settle();
    expect(sends).toBe(0);
    expect(decisions).toEqual([{id:"meeting",scope:undefined,thread:"a",review:"review",allow:false}]);
    expect(document.querySelector("textarea")?.value).toBe("keep");
  } finally {dispose();await window.happyDOM.close();}
});

test("detached chat keeps marked text out of recovery, saves the confirmed value and skips cancelled edits",async()=>{
  const edits:Parameters<ChatAPI["changeChatDraft"]>[0]["change"][]=[];
  const sent:string[]=[];
  const {document,window,dispose,settle,type,switchTo}=chatHarness({
    chatDraft:async()=>({images:[],references:[],recovery:{prompt:"明日の",fresh:true}}),
    changeChatDraft:async({change})=>{edits.push(change);},
    sendChat:async input=>{sent.push(input.prompt);return "a";},
  });
  try {
    await settle();
    const field=document.querySelector<HTMLTextAreaElement>(".composer textarea")!;
    const fire=(name:string)=>field.dispatchEvent(new window.Event(name,{bubbles:true}));
    const stored=()=>window.localStorage.getItem("chat:meeting:meeting:a:draft");
    field.focus();
    fire("compositionstart");type("明日のほうもん");
    switchTo("a","Updated");await settle();
    expect(field.value).toBe("明日のほうもん");
    expect(stored()).toBeNull();
    expect(edits).toEqual([]);
    field.form!.dispatchEvent(new window.Event("submit",{bubbles:true,cancelable:true}));
    await settle();
    expect(sent).toEqual([]);
    type("明日の");fire("compositionend");await settle();
    expect(edits).toEqual([]);
    fire("compositionstart");type("明日のほうもん");type("明日の訪問");
    expect(stored()).toBeNull();
    fire("compositionend");await settle();
    expect(JSON.parse(stored()!)).toEqual({prompt:"明日の訪問",fresh:true});
    expect(edits).toEqual([{action:"recovery",text:null}]);
    field.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    await settle();
    expect(sent).toEqual(["明日の訪問"]);
  } finally {dispose();await window.happyDOM.close();}
});

test("Solid chat keeps a new draft local while composing and submits it once with its approval setting",async()=>{
  const sent:Parameters<ChatAPI["sendChat"]>[0][]=[];
  const selected:string[]=[];
  let thread="a";
  const {document,window,settle,dispose,type,changes}=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{id:"meeting",thread},configured:true}),
    selectWindowChat:async input=>{selected.push(input.thread);thread=input.thread;return true;},
    sendChat:async input=>{sent.push(input);return "b";},
  });
  try {
    await settle();
    window.dispatchEvent(new window.Event("compositionstart"));
    changes.dispatchEvent(new Event("newChat"));
    expect(selected).toHaveLength(0);
    window.dispatchEvent(new window.Event("compositionend"));
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"n",metaKey:true,shiftKey:true}));
    await settle();
    expect(thread).toStartWith("draft:");
    const draft=thread;
    expect(document.activeElement===document.querySelector("textarea")).toBe(true);
    type("first message");
    document.querySelector("textarea")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    await settle();
    expect(sent).toHaveLength(1);
    expect(sent[0]).toMatchObject({draft,initialApproval:"ask",prompt:"first message"});
    expect(sent[0]?.thread).toBeUndefined();
    expect(selected).toEqual([draft,"b"]);
    expect(document.body.textContent).toContain("answer b");
  } finally {dispose();await window.happyDOM.close();}
});

test("Solid chat opens validated app links and leaves an unrelated conversation change out of the message log",async()=>{
  const id="434dc070-9efa-425e-9382-49ef8263521c";
  const agent="dahlia://agents/"+id+"/chat";
  const links:string[]=[];
  const refreshed:Parameters<ChatAPI["refreshChat"]>[0][]=[];
  const {window,document,settle,dispose,changes}=chatHarness({
    conversations:async()=>({...conversation("a"),messages:[{role:"assistant",created:1,
      body:"[agent]("+agent+") [canvas](dahlia-bun://meetings/"+id+"/canvas) [invalid](dahlia://agents/invalid/chat)"}]}),
    openAgentLink:async({href})=>{links.push(href);},
    showCanvas:async input=>{links.push(input.id);},
    refreshChat:async input=>{
      refreshed.push(input);
      return {threads:[{id:"b",title:"renamed",archived:false}],atCapacity:false};
    },
  });
  try {
    await settle();
    const article=document.querySelector(".chat article");
    const anchors=document.querySelectorAll<HTMLAnchorElement>(".chat-markdown a[href]");
    expect(anchors.length).toBe(2);
    for (const anchor of anchors) anchor.click();
    expect(links).toEqual([agent,id]);
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"conversation",target:{id:"meeting"},thread:"b"}}));
    await settle();
    expect(refreshed).toHaveLength(1);
    expect(refreshed[0]).toMatchObject({thread:"a",changed:["b"],includePage:false});
    expect(document.querySelector(".chat article")===article).toBe(true);
    document.querySelector<HTMLButtonElement>(".history-trigger")!.click();
    await settle();
    expect(document.querySelector(".thread-picker")?.textContent).toContain("renamed");
  } finally {dispose();await window.happyDOM.close();}
});

function queuedChat() {
  const address={id:"meeting",thread:"a"};
  const expected={provider:"test",model:"chat",accountRevision:7};
  let queue:ChatQueue={paused:true,items:[{id:"first",request:{...address,expected,prompt:"original",
    references:[{kind:"summary",id:"ref",digest:"v1"}],
    images:{provider:"test",model:"chat",jpegs:["AA==","AQ=="]}}},
    {id:"second",request:{...address,expected,prompt:"next"}}]};
  const actions:OutboxCommand[]=[];
  const view=chatHarness({
    chatOutbox:async()=>structuredClone(outboxView({queue})),
    changeOutbox:async({command})=>{
      actions.push(command);
      queue=updateQueue(address,queue,command,conversation("a"));
      if (command.action!=="draft") view.notify("outbox");
    },
    outboxImage:async({item,group,index})=>outboxImage(queue,item,group,index),
    previewReference:async()=>({digest:"v2",title:"other",date:"2026-01-01",body:"do not show"}),
  });
  return {...view,actions,queue:()=>queue};
}

test("Solid queue keeps the editing token through echoes, checks references and commits or cancels with the keyboard",async()=>{
  const {window,document,settle,notify,actions,dispose,queue}=queuedChat();
  const edit=()=>document.querySelector<HTMLButtonElement>('.waiting-actions [aria-label="待機中の質問を編集"]')!.click();
  const keyboard=(key:string,options:object={})=>document.querySelector<HTMLTextAreaElement>(".waiting-body textarea")!.dispatchEvent(
    new window.KeyboardEvent("keydown",{key,bubbles:true,cancelable:true,...options}));
  try {
    await settle();
    edit();
    await settle();
    const field=document.querySelector<HTMLTextAreaElement>(".waiting-body textarea")!;
    expect(document.activeElement===field).toBe(true);
    expect(document.body.textContent).toContain("確認した内容を取得できません");
    expect(document.body.textContent).not.toContain("do not show");
    field.value="/learn changed";
    field.dispatchEvent(new window.Event("input",{bubbles:true}));
    await settle();
    keyboard("Enter",{metaKey:true});
    expect(queue().items[0]!.request.prompt).toBe("original");
    expect(actions.some(item=>item.action==="save")).toBe(false);
    keyboard("Escape",{isComposing:true});
    expect(queue().editing).toBeDefined();
    keyboard("Escape");
    await settle();
    expect(queue().editing).toBeUndefined();
    edit();
    await settle();
    const next=document.querySelector<HTMLTextAreaElement>(".waiting-body textarea")!;
    const token=queue().editing!.token;
    expect(next.value).toBe("original");
    document.querySelector<HTMLButtonElement>('.waiting-body [aria-label="参照を外す"]')!.click();
    next.value="rewritten";
    next.dispatchEvent(new window.Event("input",{bubbles:true}));
    notify("outbox");
    await settle();
    expect(document.querySelector<HTMLTextAreaElement>(".waiting-body textarea")===next).toBe(true);
    expect(queue().editing?.prompt).toBe("rewritten");
    keyboard("Enter",{metaKey:true});
    await settle();
    expect(actions.at(-1)).toMatchObject({action:"save",id:"first",token,prompt:"rewritten"});
    expect(queue().items[0]!.request.references).toBeUndefined();
    expect(document.querySelector(".waiting-text")?.textContent).toBe("rewritten");
    expect(document.querySelector<HTMLTextAreaElement>(".composer textarea")?.value).toBe("");
  } finally {dispose();await window.happyDOM.close();}
});

test("Solid queue keeps marked input local across refresh and saves only the confirmed question",async()=>{
  const {window,document,settle,notify,actions,dispose,queue}=queuedChat();
  try {
    await settle();
    document.querySelector<HTMLButtonElement>('.waiting-actions [aria-label="待機中の質問を編集"]')!.click();
    await settle();
    const field=document.querySelector<HTMLTextAreaElement>(".waiting-body textarea")!;
    const input=(value:string)=>{field.value=value;field.dispatchEvent(new window.Event("input",{bubbles:true}));};
    const fire=(name:string)=>field.dispatchEvent(new window.Event(name,{bubbles:true}));
    const key=(key:string)=>field.dispatchEvent(new window.KeyboardEvent("keydown",{key,metaKey:key==="Enter",bubbles:true,cancelable:true}));
    fire("compositionstart");input("へんしゅう");
    notify("outbox");await settle();
    expect(queue().editing?.prompt).toBe("original");
    expect(field.isConnected && field.value).toBe("へんしゅう");
    key("Enter");key("Escape");
    field.form!.dispatchEvent(new window.Event("submit",{bubbles:true,cancelable:true}));
    await settle();
    expect(actions.map(command=>command.action)).toEqual(["edit"]);
    field.value="original";fire("compositionend");
    expect(actions).toHaveLength(1);
    fire("compositionstart");input("へんしゅう");
    field.value="編集";fire("compositionend");input("編集");await settle();
    expect(actions.map(command=>command.action)).toEqual(["edit","draft"]);
    expect(queue().editing?.prompt).toBe("編集");
    key("Enter");await settle();
    expect(queue().items[0]?.request.prompt).toBe("編集");
    expect(queue().editing).toBeUndefined();
  } finally {dispose();await window.happyDOM.close();}
});

test("Solid queue uses image groups, promotes, pauses, resumes and removes by item id",async()=>{
  const {window,document,settle,actions,dispose,queue}=queuedChat();
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle();
    click('.waiting-images [aria-label="添付画像 1"]');
    await settle();
    expect(document.querySelector(".chat-image-preview img")?.getAttribute("src")).toEndWith("AA==");
    click('.chat-image-preview [aria-label="次の画像"]');
    await settle();
    expect(document.querySelector(".chat-image-preview img")?.getAttribute("src")).toEndWith("AQ==");
    click('.chat-image-preview [aria-label="閉じる"]');
    await settle();
    click('.waiting-images [aria-label="画像 1 を外す"]');
    await settle();
    expect(queue().items[0]?.request.images?.jpegs).toEqual(["AQ=="]);
    click('.chat-queue li:nth-child(2) [aria-label="今すぐ送信"]');
    await settle();
    expect(queue().items.map(item=>item.id)).toEqual(["second","first"]);
    click(".chat-queue header button");
    await settle();
    expect(queue().paused).toBe(true);
    click(".chat-queue header button");
    await settle();
    click('.waiting-actions [aria-label="待機列から削除"]');
    await settle();
    expect(actions.map(item=>item.action)).toEqual(["removeImage","promote","pause","resume","remove"]);
    expect(queue().items.map(item=>item.id)).toEqual(["first"]);
  } finally {dispose();await window.happyDOM.close();}
});

test("Solid queue requires a known route and a new account revision before reconfirming",async()=>{
  const commands:OutboxCommand[]=[];
  const {window,document,settle,dispose}=chatHarness({
    chatOutbox:async()=>({queue:{error:"changed",items:[{id:"old",request:{
      id:"meeting",thread:"a",prompt:"held",expected:{provider:"Pi",model:"unity-x",accountRevision:6}}}]}}),
    changeOutbox:async({command})=>{commands.push(command);},
  });
  try {
    await settle();
    const confirm=document.querySelector<HTMLButtonElement>(".waiting-error button")!;
    expect(confirm.textContent).toBe("現在の接続でこの1件を送信");
    expect(confirm.disabled).toBe(true);
    confirm.click();
    expect(commands).toHaveLength(0);
  } finally {dispose();await window.happyDOM.close();}
});

test("Solid feedback chooses only a permitted steer attempt and keeps Stop in the empty send slot",async()=>{
  const sent:OutboxCommand[]=[];
  const {document,window,settle,dispose,type}=chatHarness({
    conversations:async()=>({...conversation("a"),running:true,activeThread:"a",runId:"r",steerAttempt:"r",followUp:"queue"}),
    changeOutbox:async({command})=>{sent.push(command);},
  });
  try {
    await settle();
    expect(document.querySelector(".composer-send")?.textContent).toBe("中止");
    type("feedback");
    expect(document.querySelector(".composer-send")?.textContent).toBe("待機列に追加");
    document.querySelector("textarea")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true,metaKey:true}));
    await settle();
    expect(sent).toHaveLength(1);
    expect(sent[0]).toMatchObject({action:"add",attempt:"r",item:{request:{prompt:"feedback"}}});
  } finally {dispose();await window.happyDOM.close();}
});

const route={provider:"Pi",model:"unity-next",workspace:"team.cloud.databricks.com",service:"system.ai.next"};
const agent={agent:"Assistant",paused:false};
const reviewCases={
  external:{id:"external",kind:"external",service:"docs",host:"example.invalid",owner:"Pi",name:"write",arguments:'{"content":"<b>plain</b>"}',fallback:"unavailable",remainingReviews:2},
  mcpPage:{id:"mcp",kind:"mcpPage",action:"finished",service:"docs",host:"example.invalid",url:"https://example.invalid/docs",message:"finish"},
  web:{id:"web",kind:"web",operation:"web_search",arguments:"public query"},
  settings:{id:"settings",kind:"settings",changes:[{id:"summary.model",label:{ja:"モデル",en:"Model"},applies:"generation",before:"Pi/old",after:"Pi/unity-next"}]},
  file:{id:"files",kind:"file",action:"replace",path:"notes.md",before:"old\nsame\n",body:"new\nsame\n"},
  project:{id:"project",kind:"project",action:"update",before:{name:"project",instructions:"old"},after:{name:"next",instructions:"new"}},
  schedule:{id:"schedule",kind:"schedule",...agent,action:"create",automatic:route,draft:{trigger:"daily",minutes:540,prompt:"Check"}},
  schedules:{id:"schedules",kind:"schedules",...agent,schedules:[]},
  reminders:{id:"reminders",kind:"reminders",...agent,action:"create",items:[{at:1000,note:"check agenda"}]},
  calendar:{id:"calendar",kind:"calendar",action:"busy",source:"mac",destination:"fixture",missing:[],range:{from:1000,to:5000},busy:[{start:2000,end:3000}]},
  calendarEdit:{id:"edit",kind:"calendarEdit",action:"create",calendarID:"id",title:"calendar",fields:{title:"demo",start:1000,end:3000}},
  workers:{id:"workers",kind:"workers",...agent,action:"launch",suggested:true,message:"Review",destination:route},
  threads:{id:"thread",kind:"threads",action:"launch",model:route,title:"thread",prompt:"task"},
  delegation:{id:"delegation",kind:"delegation",action:"launch",title:"helper",prompt:"help",destination:route,recipient:route},
  inbox:{id:"inbox",kind:"inbox",...agent,action:"close",events:[]},
  checklist:{id:"check",kind:"checklist",...agent,action:"read",body:"item"},
  soul:{id:"soul",kind:"soul",...agent,action:"edit",before:"old",after:"new"},
} satisfies {[K in Exclude<ToolReview["kind"],"workerWait">]:ToolReview & {kind:K}};

test("Solid review matches the existing disclosures, decisions and route gates for every proposal kind",async()=>{
  for (const review of Object.values(reviewCases)) for (const catalog of [[],[route]]) {
    const {document,window,settle,dispose,setLanguage}=chatHarness({
      models:async()=>catalog,
      conversations:async()=>({...conversation("a"),review}),
    });
    try {
      await settle();
      const expected=reviewDisclosures(!!catalog.length)[review.kind];
      const actual=document.querySelector(".tool-review")!;
      expect(actual.textContent,review.id).toBe(expected.text);
      expect(actual.getAttribute("aria-label"),review.id).toBe(expected.label);
      const accept=actual.querySelector<HTMLButtonElement>(".actions button:last-child")!;
      expect(accept.disabled,review.id).toBe("requiresModel" in expected && !catalog.length);
      expect(accept.className,review.id).toBe("danger" in expected ? "danger":"primary");
      setLanguage("en");await settle();
      expect(document.querySelector(".tool-review")===actual,review.id).toBe(true);
      expect(actual.getAttribute("aria-label"),review.id).not.toBe(expected.label);
      expect(accept.disabled,review.id).toBe("requiresModel" in expected && !catalog.length);
      if (review.kind==="calendar") {
        const time=new Intl.DateTimeFormat("en",{dateStyle:"medium",timeStyle:"short"});
        expect(actual.textContent).toContain(time.formatRange(2000,3000));
      }
      setLanguage("ja");await settle();
      expect(actual.textContent,review.id).toBe(expected.text);
    } finally {dispose();await window.happyDOM.close();}
  }
});

test("Solid review preserves expanded file details, prevents duplicate approvals and retries only on failure",async()=>{
  const calls:Parameters<ChatAPI["reviewTool"]>[0][]=[];
  const review=reviewCases.file;
  const {window,document,settle,dispose,setLanguage}=chatHarness({
    conversations:async()=>({...conversation("a"),review}),
    refreshChat:async()=>({page:{...conversation("a"),review:calls.length===1 ? review : undefined},threads:[],atCapacity:false}),
    reviewTool:async input=>{calls.push(input);if (calls.length===1) throw Error("retry");},
  });
  try {
    await settle();
    const details=document.querySelector<HTMLDetailsElement>(".file-review details")!;
    details.open=true;
    const resize=document.querySelector<HTMLButtonElement>(".review-size")!;
    resize.click();
    await settle();
    setLanguage("en");await settle();
    expect(document.querySelector("dialog[open]")?.getAttribute("aria-label")).toBe("Review document replacement");
    expect(document.querySelector(".file-added strong")?.textContent).toContain("Line 1");
    expect(document.querySelector(".tool-review button.danger")?.textContent).toBe("Overwrite document");
    expect(document.querySelector("dialog[open] details")===details).toBe(true);
    expect(details.open).toBe(true);
    setLanguage("ja");await settle();
    expect(document.querySelector("dialog[open] details")===details).toBe(true);
    expect(calls).toHaveLength(0);
    resize.click();
    await settle();
    expect(document.activeElement===resize).toBe(true);
    const button=document.querySelector<HTMLButtonElement>(".tool-review button.danger")!;
    button.click();button.click();
    await settle();
    expect(calls).toHaveLength(1);
    expect(calls[0]).toMatchObject({thread:"a",review:"files",allow:true});
    expect(button.disabled).toBe(false);
    resize.click();
    await settle();
    button.click();
    await settle();
    expect(calls).toHaveLength(2);
    expect(document.querySelector("dialog[open],.tool-review")).toBeNull();
  } finally {dispose();await window.happyDOM.close();}
});

test("Solid review separates ending a worker wait from stopping generation",async()=>{
  for (const stop of [false,true]) {
    const commands:string[]=[];
    const {window,document,settle,dispose}=chatHarness({
      conversations:async()=>({...conversation("a"),running:true,activeThread:"a",runId:"run",
        review:{kind:"workerWait",id:"wait",item:{title:"job"},deadline:Date.now()+30000}}),
      reviewTool:async({review,allow})=>{commands.push(review+" "+allow);},
      interrupt:async({runId})=>{commands.push(runId);},
    });
    try {
      await settle();
      expect(document.querySelector('[role=timer]')?.textContent).toContain("秒");
      const buttons=document.querySelectorAll<HTMLButtonElement>(".worker-wait button");
      expect(buttons[0]?.textContent).toBe("待機だけ終了");
      expect(buttons[1]?.textContent).toBe("生成を中止する");
      buttons[stop ? 1 : 0]!.click();
      await settle();
      expect(commands).toEqual(stop ? ["run"] : ["wait false"]);
    } finally {dispose();await window.happyDOM.close();}
  }
});

test("Solid references page past the current chat, review only the chosen position, and send only the confirmed digest",async()=>{
  const sent:Parameters<ChatAPI["sendChat"]>[0][]=[];
  const offsets:number[]=[];
  const draft:Awaited<ReturnType<ChatAPI["chatDraft"]>>={images:[],references:[]};
  const source={id:"b",kind:"thread",position:11} as const;
  const {document,window,settle,dispose}=chatHarness({
    chatDraft:async()=>structuredClone(draft),
    changeChatDraft:async({change})=>{
      if (change.action==="references") draft.references=change.references;
      if (change.action==="clear") draft.references=[];
    },
    searchChats:async({offset=0,surface})=>{
      expect(surface).toBe("references");
      offsets.push(offset);
      return {items:[{thread:offset ? "b" : "a",title:offset ? "Other" : "Current",position:11,archived:false,updated:10,target:{id:"meeting"}}],more:!offset};
    },
    previewReference:async value=>{
      expect(value).toEqual(source);
      return {title:"Other",date:"2026-01-01",body:"Only up to #11",digest:"confirmed",count:11,limited:true};
    },
    sendChat:async input=>{sent.push(input);return "a";},
  });
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle();
    click(".reference-trigger");
    await settle();
    await Bun.sleep(10);
    await settle();
    expect(document.querySelector(".reference-picker .search-scopes")).toBeNull();
    expect(document.querySelector(".reference-results")?.textContent).not.toContain("Current");
    click(".reference-results button.quiet");
    await settle();
    expect(offsets).toEqual([0,1]);
    const input=document.querySelector(".reference-picker input")!;
    input.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true,cancelable:true}));
    await settle();
    expect(document.querySelector(".reference-review pre")?.textContent).toBe("Only up to #11");
    expect(draft.references).toHaveLength(0);
    expect(document.querySelector<HTMLButtonElement>(".composer-send")?.disabled).toBe(true);
    click(".reference-review button");
    await settle();
    expect(sent).toHaveLength(0);
    expect(document.querySelector(".reference-chips pre")?.textContent).toBe("Only up to #11");
    click(".composer-send");
    await settle();
    expect(sent[0]?.references).toEqual([{...source,digest:"confirmed"}]);
    expect(draft.references).toHaveLength(0);
  } finally {dispose();}
});

test("Solid references discard a late preview after Back and never attach a failed preview",async()=>{
  const pending=Promise.withResolvers<Awaited<ReturnType<ChatAPI["previewReference"]>>>();
  let edits=0,attempts=0;
  const {document,settle,dispose}=chatHarness({
    searchChats:async()=>({items:[{thread:"b",title:"Other",archived:false,updated:1,target:{id:"meeting"}}],more:false}),
    previewReference:async()=>{if (++attempts===1) return pending.promise;throw Error("preview unavailable");},
    changeChatDraft:async()=>{edits++;},
  });
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle();
    click(".reference-trigger");
    for (let i=0;i<2;i++) {
      await settle();
      await Bun.sleep(10);
      await settle();
      click(".reference-results button");
      await settle();
      if (!i) click(".reference-back");
    }
    pending.resolve({title:"old",body:"stale preview",date:"",digest:"old"});
    await settle();
    expect(document.querySelector(".reference-picker [role=alert]")?.textContent).toContain("preview unavailable");
    expect(document.body.textContent).not.toContain("stale preview");
    expect(document.querySelector(".reference-review button")).toBeNull();
    expect(edits).toBe(0);
  } finally {dispose();}
});

test("Solid work loads saved operations on demand, pages, retries and isolates late pages",async()=>{
  const calls:(number|undefined)[]=[];
  const stale=Promise.withResolvers<Awaited<ReturnType<ChatAPI["chatOperations"]>>>();
  const {document,settle,switchTo,dispose}=chatHarness({
    conversations:async input=>{
      const data=conversation(input.thread!);
      if (input.thread==="a") {
        data.messages[1]!.work=[{attempt:"stored",count:2,status:"answered",duration:1500}];
        data.messages[1]!.compaction={summary:"saved recap",before:200,after:100};
      }
      return data;
    },
    chatOperations:async({before,thread,attempt})=>{
      expect([thread,attempt]).toEqual(["a","stored"]);
      calls.push(before);
      if (calls.length===1) throw Error("offline read failed");
      if (calls.length===4) return stale.promise;
      if (before) return {items:[{name:":thinking",position:1,status:"completed"}],nextBefore:3};
      return {items:[{name:"query_meetings",position:2,status:"declined",excerpt:"excerpt",truncated:true}],before:2};
    },
  });
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle();
    expect(calls).toHaveLength(0);
    expect(document.querySelector(".chat-recap")?.textContent).toContain("saved recap");
    expect(document.querySelector(".work-duration")?.textContent).toContain("2 秒");
    click(".work-toggle");
    await settle();
    expect(document.querySelector(".work-log [role=alert]")?.textContent).toContain("offline read failed");
    click(".work-log [role=alert] button");
    await settle();
    expect(document.querySelector(".chat-operation[data-state=declined]")?.textContent).toContain("excerpt…");
    click(".operation-list nav button");
    await settle();
    expect(document.querySelector(".operation-excerpt")?.textContent).toContain("answer a");
    click(".operation-list nav button:nth-child(2)");
    await settle();
    switchTo("b");
    await settle();
    stale.resolve({items:[{name:"late",position:2,status:"completed"}]});
    await settle();
    expect(calls).toEqual([undefined,undefined,2,3]);
    expect(document.querySelector(".work-log")).toBeNull();
  } finally {dispose();}
});

test("Solid work only reloads the live operation list on revision changes and ignores old reads",async()=>{
  const stale=Promise.withResolvers<Awaited<ReturnType<ChatAPI["chatOperations"]>>>();
  let calls=0;
  const {document,settle,dispose}=chatHarness({
    conversations:async()=>({...conversation("a"),running:true,runId:"live",started:Date.now(),activeThread:"a",reviewing:true}),
    chatProgress:async({cursor})=>{
      const offset=cursor?.offset ?? 0;
      return {attempt:"live",offset,more:offset<2,text:"x",work:{count:1,revision:offset===2 ? 2 : 1}};
    },
    chatOperations:async()=>++calls===1 ? stale.promise : {items:[{name:"dahlia_guide",position:1,status:"completed"}]},
  });
  try {
    await settle();
    for (let i=0;i<10 && calls<2;i++) {await Bun.sleep(5);await settle();}
    expect(calls).toBe(2);
    stale.resolve({items:[{name:"stale",position:1,status:"running"}]});
    await settle();
    expect(document.querySelector(".chat-running [role=status]")?.textContent).toContain("審査中");
    expect(document.querySelector(".chat-partial")?.textContent).toBe("xxx");
    expect(document.querySelector(".chat-operation[open] code")?.textContent).toBe("dahlia_guide");
  } finally {dispose();}
});

test("Solid slash commands handle clear locally, queue compact and never run a command with attached references",async()=>{
  const commands:OutboxCommand[]=[];
  let sent=0;
  const {document,settle,dispose,type}=chatHarness({
    conversations:async()=>({...conversation("a"),canCompact:true}),
    refreshChat:async()=>({page:{...conversation("a"),canCompact:true},threads:[],atCapacity:false}),
    sendChat:async()=>{sent++;return "a";},
    changeOutbox:async({command})=>{commands.push(command);},
  });
  const send=()=>document.querySelector<HTMLButtonElement>(".composer-send")!.click();
  try {
    await settle();
    type("/clear next question");
    send();
    await settle();
    expect(document.querySelector("textarea")?.value).toBe("next question");
    type("/compact now");
    expect(document.querySelector<HTMLButtonElement>(".composer-send")!.disabled).toBe(true);
    document.querySelector<HTMLButtonElement>(".fresh-session button")!.click();
    await settle();
    send();
    await settle();
    expect(commands).toMatchObject([{action:"add",item:{request:{prompt:"/compact now",thread:"a"}}}]);
    expect(sent).toBe(0);
  } finally {dispose();}
  const attached=chatHarness({
    chatDraft:async()=>({images:[],references:[{source:{kind:"summary",id:"meeting"},preview:{title:"test",date:"",digest:"saved",body:"private"}}]}),
    changeOutbox:async({command})=>{commands.push(command);},
  });
  try {
    await attached.settle();
    attached.type("/learn note");
    attached.document.querySelector("textarea")!.dispatchEvent(new attached.window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    await attached.settle();
    expect(commands).toHaveLength(1);
    expect(attached.document.querySelector(".reference-chips")?.textContent).toContain("参照を外してください");
  } finally {attached.dispose();}
});

test("Solid learning keeps Stop usable for a locked new draft and sends the running command's actual address",async()=>{
  const request=Promise.withResolvers<Awaited<ReturnType<ChatAPI["learn"]>>>();
  const stops:Parameters<ChatAPI["interrupt"]>[0][]=[];
  const view=chatHarness({
    learn:async()=>request.promise,
    interrupt:async input=>{stops.push(input);request.reject(Error("cancelled"));},
    refreshChat:async({includePage})=>({page:includePage ? {...conversation(""),activeThread:"",runId:"learning",running:true} : undefined,threads:[],atCapacity:false}),
  });
  try {
    await view.settle();
    view.switchTo("draft:"+crypto.randomUUID());
    await view.settle();
    view.type("/learn note");
    const button=()=>view.document.querySelector<HTMLButtonElement>(".composer-send")!;
    button().click();
    await view.settle();
    view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"conversation",target:{id:"meeting"},thread:""}}));
    await view.settle();
    expect(button().textContent).toBe("中止");
    expect(button().disabled).toBe(false);
    button().click();
    await view.settle();
    expect(stops).toEqual([{id:"meeting",scope:undefined,thread:"",runId:"learning"}]);
    expect(view.document.querySelector("textarea")?.value).toBe("/learn note");
  } finally {view.dispose();}
});

test("Solid learning saves only a reviewed proposal and keeps the prompt on cancel",async()=>{
  const saved:Parameters<ChatAPI["saveSkill"]>[0][]=[];
  const proposal={name:"review",description:"demo",instructions:"original",revision:0};
  const {document,window,settle,dispose,type,switchTo}=chatHarness({
    learn:async()=>proposal,saveSkill:async value=>{saved.push(value);},
  });
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle();
    switchTo("draft:"+crypto.randomUUID());
    await settle();
    type("/learn note");
    click(".composer-send");
    await settle();
    click(".skill-editor button:last-child");
    await settle();
    expect(document.querySelector(".composer textarea")?.getAttribute("disabled")).toBeNull();
    expect(document.querySelector("textarea")?.value).toBe("/learn note");
    click(".composer-send");
    await settle();
    const editor=document.querySelector<HTMLTextAreaElement>(".skill-editor textarea")!;
    editor.value="edited";
    editor.dispatchEvent(new window.Event("input",{bubbles:true}));
    await settle();
    expect(saved).toBeEmpty();
    click(".skill-editor button");
    await settle();
    expect(saved).toEqual([{...proposal,archived:false,instructions:"edited"}]);
    expect(document.querySelector("textarea")?.value).toBe("");
  } finally {dispose();}
});

test("open chat skill suggestions follow the display language without reloading skills or losing the draft",async()=>{
  let reads=0;
  const {window,document,settle,dispose,type,setLanguage}=chatHarness({mySkills:async()=>{reads++;return [];}});
  Object.assign(window.HTMLElement.prototype,{showPopover(){},scrollIntoView(){}});
  const label=()=>document.querySelector('.chat-commands [aria-selected="true"] small')?.textContent;
  try {
    await settle();
    const field=document.querySelector("textarea")!;
    type("/skill:meeting-reviewer");await settle();
    expect(label()).toBe("会議レビュー");
    setLanguage("en");await settle();
    expect(label()).toBe("Meeting review");
    setLanguage("ja");await settle();
    expect(label()).toBe("会議レビュー");
    expect(document.activeElement===field).toBe(true);
    expect(field.value).toBe("/skill:meeting-reviewer");
    expect(reads).toBe(1);
  } finally {dispose();}
});

test("Solid plugin commands require confirmation against the current body before inserting a draft",async()=>{
  let reads=0,sent=0;
  const {window,document,settle,dispose,type}=chatHarness({
    pluginCommands:async()=>[{plugin:"local",name:"prep",id:"demo",kind:"prompt",description:"demo"}],
    pluginText:async()=>++reads===1 ? "first" : "changed",
    sendChat:async()=>{sent++;return "a";},
  });
  Object.assign(window.HTMLElement.prototype,{showPopover(){},hidePopover(){},scrollIntoView(){}});
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle();
    type("/plugin:prep");
    await settle();
    click(".chat-commands button");
    await settle();
    expect(document.querySelector(".plugin-insertion pre")?.textContent).toBe("first");
    click(".plugin-insertion .primary");
    await settle();
    expect(document.querySelector(".plugin-insertion [role=alert]")?.textContent).toContain("確認をやり直し");
    expect(document.querySelector("textarea")?.value).toBe("/plugin:prep");
    click(".plugin-insertion .actions button");
    await settle();
    type("/plugin:prep");
    await settle();
    click(".chat-commands button");
    await settle();
    click(".plugin-insertion .primary");
    await settle();
    expect(document.querySelector("textarea")?.value).toBe("[local · prep]\nchanged\n\n");
    expect(sent).toBe(0);
  } finally {dispose();}
});

test("Solid delegations separate task cancellation from notification stop and page through local results",async()=>{
  const running={id:"first",title:"active request",status:"running",delivery:"pending",created:1,started:2,finished:null,
    prompt:"question",summary:null} as const;
  const done={...running,id:"second",title:"completed request",status:"completed",finished:3} as const;
  const stops:Parameters<ChatAPI["stopDelegation"]>[0][]=[];
  const pages:number[]=[];
  const {document,settle,dispose,copies}=chatHarness({
    conversations:async()=>{
      const data=conversation("a");
      data.messages[0]!.helpers=[running,done];
      data.delegations={items:[running,done]};
      return data;
    },
    stopDelegation:async value=>{stops.push(value);},
    delegationDetails:async input=>{
      expect(input).toMatchObject({task:"second",thread:"a"});
      return {...done,provider:"demo",model:"local",excerpt:"first page",truncated:true,answerPages:2};
    },
    delegationResult:async({page})=>{pages.push(page);return "second page";},
  });
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle();
    expect(document.querySelectorAll(".helper-activity")).toHaveLength(1);
    click('[data-helper="first"] + .helper-stop');
    click('[data-helper="second"] + .helper-stop');
    await settle();
    expect(stops).toMatchObject([{task:"first",notification:false},{task:"second",notification:true}]);
    click('[data-helper="second"]');
    await settle();
    expect(document.querySelector(".helper-answer p")?.textContent).toBe("first page");
    click(".helper-answer nav button:last-child");
    await settle();
    expect(document.querySelector(".helper-answer p")?.textContent).toBe("second page");
    click('.helper-answer button[aria-label="このページをコピー"]');
    await settle();
    expect(copies).toEqual(["second page"]);
    click(".helper-answer nav button");
    await settle();
    expect(document.querySelector(".helper-answer p")?.textContent).toBe("first page");
    expect(pages).toEqual([1]);
    click(".helper-back");
    await settle();
    expect(document.querySelector(".helper-reader")).toBeNull();
  } finally {dispose();}
});

test("Solid helper history reads on demand and does not show a delayed older page after going back",async()=>{
  const pending=Promise.withResolvers<Awaited<ReturnType<ChatAPI["delegationPage"]>>>();
  const pageCalls:string[]=[];
  const item={id:"recent",title:"recent",status:"completed",delivery:"received",created:1,started:2,finished:3,
    prompt:"question",summary:null} as const;
  const {document,settle,dispose}=chatHarness({
    conversations:async()=>({...conversation("a"),delegations:{items:[item],next:"cursor"}}),
    delegationPage:async({before})=>{pageCalls.push(before!);return pending.promise;},
  });
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle();
    expect(document.querySelector(".helper-row")).toBeNull();
    click(".helper-activity .related-toggle");
    await settle();
    expect(pageCalls).toHaveLength(0);
    click(".helper-activity nav button:last-child");
    await settle();
    click(".helper-activity nav button");
    await settle();
    pending.resolve({items:[{...item,id:"old",title:"old"}]});
    await settle();
    expect(pageCalls).toEqual(["cursor"]);
    expect(document.querySelector(".helper-open")?.getAttribute("data-helper")).toBe("recent");
  } finally {dispose();}
});

test("Solid Agent opens a worker only after marking a completed report seen and can return home",async()=>{
  const calls:string[]=[];
  let thread="a";
  const {document,settle,dispose}=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{scope:"agent",id:"bot",thread},configured:true}),
    conversations:async()=>{
      const data=conversation(thread);
      data.agentThread="a";
      data.threads[1]!.worker={id:"task",status:"completed",revision:3,seen:calls.includes("seen3"),notice:"report",placement:"active",resolution:null};
      data.workers=[{id:"task",thread:"b",title:"report",status:"completed",notice:"report",created:1,runId:"r",resolution:null}];
      return data;
    },
    changeTask:async({action,revision})=>{calls.push(action+revision);},
    selectWindowChat:async input=>{thread=input.thread;calls.push(thread);return true;},
  });
  try {
    await settle();
    document.querySelector<HTMLButtonElement>(".worker-activity > button")!.click();
    await settle();
    expect(calls).toEqual(["seen3","b"]);
    Array.from(document.querySelectorAll<HTMLButtonElement>(".thread-bar button")).find(button=>button.textContent==="戻る")!.click();
    await settle();
    expect(thread).toBe("a");
  } finally {dispose();}
});

test("Solid refuses to send stale material when reloading the draft after reference removal fails",async()=>{
  let reads=0;
  const sent:Parameters<ChatAPI["sendChat"]>[0][]=[];
  const {document,settle,dispose,type}=chatHarness({
    chatDraft:async()=>{
      if (++reads===2) throw Error("read failed");
      return {images:[],references:reads===1 ? [{source:{kind:"summary",id:"m"},preview:{title:"old",date:"",body:"secret",digest:"v1"}}] : []};
    },
    sendChat:async input=>{sent.push(input);return "a";},
  });
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle();
    type("keep me");
    click(".reference-chips button");
    await settle();
    expect(document.querySelector<HTMLButtonElement>(".composer-send")?.disabled).toBe(true);
    click(".chat [role=alert] button");
    await settle();
    click(".composer-send");
    await settle();
    expect(sent).toHaveLength(1);
    expect(sent[0]?.prompt).toBe("keep me");
    expect(sent[0]?.references).toBeUndefined();
  } finally {dispose();}
});

function chatControls(view:ReturnType<typeof chatHarness>) {
  const {document,window,settle}=view;
  return {
    async click(selector:string) {
      document.querySelector<HTMLButtonElement>(selector)!.click();
      await settle();
    },
    async select(selector:string,value:string) {
      const input=document.querySelector<HTMLSelectElement>(selector)!;
      input.value=value;
      input.dispatchEvent(new window.Event("change",{bubbles:true}));
      await settle();
    },
    async openModels(parent=".composer") {
      const panel=document.querySelector(parent+" .chat-model-popup")!;
      panel.dispatchEvent(Object.assign(new window.Event("toggle"),{newState:"open"}));
      await settle();
    },
    async accountsChanged() {
      view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences",providerAccounts:true}}));
      await settle();
    },
  };
}

test("Solid meeting access is exclusive with external services, retained on failure and consumed once on success",async()=>{
  const sent:Parameters<ChatAPI["sendChat"]>[0][]=[];
  const view=chatHarness({
    sendChat:async input=>{sent.push(input);if (sent.length===1) throw Error("offline");return "a";},
  });
  const {click}=chatControls(view);
  try {
    await view.settle();
    view.type("first");
    await click(".transcript-permission input");
    expect(view.document.querySelector(".service-start")).toBeNull();
    await click(".composer-send");
    expect(view.document.querySelector(".follow-transcript")).toBeTruthy();
    await click(".composer-send");
    expect(view.document.querySelector(".follow-transcript")).toBeNull();
    view.type("second");
    await click(".composer-send");
    expect(sent.map(input=>input.followTranscript)).toEqual([true,true,undefined]);
    expect(sent.every(input=>!input.searchMeetings && !input.external)).toBe(true);
  } finally {view.dispose();}
});

test("Solid personal access never steers a granted question and does not reuse access for the next item",async()=>{
  const commands:OutboxCommand[]=[];
  const data={...conversation("a"),running:true,runId:"r",activeThread:"a",steerAttempt:"r",followUp:"steer" as const};
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{id:"",scope:"personal",thread:"a"},configured:true}),
    conversations:async()=>data,refreshChat:async()=>({page:data,threads:[],atCapacity:false}),
    changeOutbox:async({command})=>{commands.push(command);},
  });
  const {click}=chatControls(view);
  try {
    await view.settle();
    view.type("first");
    await click(".composer-access input");
    await click(".composer-access label:nth-child(2) input");
    expect(view.document.querySelector(".meeting-grant")?.textContent).toContain("キャンバス");
    await click(".composer-send");
    view.type("next");
    await click(".composer-send");
    expect(commands.map(command=>command.action==="add" && [command.item.request.searchMeetings,command.attempt])).toEqual([
      ["withCanvas",undefined],[undefined,"r"],
    ]);
  } finally {view.dispose();}
});

test("Solid external selection blocks changes in flight, never substitutes a host and ignores late catalog responses",async()=>{
  const first={host:"first",services:["org.demo.tools"]},second={...first,host:"second"};
  const delayed=Promise.withResolvers<typeof first[]>();
  let reads=0,managed=0;
  const sent:Parameters<ChatAPI["sendChat"]>[0][]=[];
  const view=chatHarness({
    gateways:async()=>++reads===1 ? [first,second] : reads===2 ? delayed.promise : [second],
    openGatewaySettings:async()=>{managed++;return true;},
    sendChat:async input=>{sent.push(input);return "a";},
  });
  const {click,select,accountsChanged}=chatControls(view);
  try {
    await view.settle();
    expect(reads).toBe(0);
    view.type("hello");
    await click(".service-start");
    await click(".service-manage");
    expect(managed).toBe(1);
    await select(".service-picker select","first/org.demo.tools");
    expect(view.document.querySelector(".transcript-permission")).toBeNull();
    await accountsChanged();
    expect(view.document.querySelector<HTMLButtonElement>(".composer-send")!.disabled).toBe(true);
    await accountsChanged();
    delayed.resolve([first]);
    await view.settle();
    expect(view.document.querySelector(".service-picker [role=alert]")?.textContent).toContain("無効");
    view.document.querySelector("textarea")!.dispatchEvent(new view.window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    await view.settle();
    expect(sent).toBeEmpty();
    await select(".service-picker select","second/org.demo.tools");
    await click(".composer-send");
    expect(sent[0]?.external).toEqual({host:"second",service:"org.demo.tools"});
    expect(view.document.querySelector(".service-grant")).toBeNull();
    expect(view.document.querySelector(".transcript-permission")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid access respects changes in the Agent tool policy without reinstating a previous grant",async()=>{
  let denied:string[]=[];
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{scope:"agent",id:"bot",thread:"a"},configured:true,
      agent:{id:"bot",name:"bot",soul:"",memory:"",dreaming:false,revision:1,paused:false,skills:[],workerDenied:denied}}),
  });
  const {click}=chatControls(view);
  try {
    await view.settle();
    await click(".composer-access input");
    expect(view.document.querySelector(".meeting-grant")).toBeTruthy();
    denied=["*"];
    view.notify("chatWindows");
    await view.settle();
    expect(view.document.querySelector(".composer-access input,.service-start,.meeting-grant")).toBeNull();
    denied=["get_meeting_canvas","get_meeting_transcript"];
    view.notify("chatWindows");
    await view.settle();
    expect(view.document.querySelector(".meeting-grant")).toBeNull();
    await click(".composer-access input");
    expect(view.document.querySelectorAll(".composer-access input")).toHaveLength(1);
    expect(view.document.querySelector(".composer-access")?.textContent).not.toContain("確定文字起こし");
  } finally {view.dispose();}
});

test("Solid review settings keep unavailable selections, use the Pi catalog and submit the exact previous config once",async()=>{
  const previous={reviewProvider:"legacy",reviewModel:"old",triageHost:"gone"};
  const saves:Parameters<ChatAPI["saveAutoReview"]>[0][]=[];
  const pending=Promise.withResolvers<void>();
  const view=chatHarness({
    autoReviewConfig:async()=>previous,
    models:async input=>input.piOnly ? [{provider:"Pi",model:"review"},{provider:"Pi",model:"hidden",hidden:true}] : [{provider:"test",model:"chat"}],
    gateways:async()=>[{host:"example",services:[]}],
    saveAutoReview:async input=>{saves.push(input);return pending.promise;},
  });
  const {click,select}=chatControls(view);
  const field='.auto-review-config [data-setting="agents.autoReviewModel"]';
  try {
    await view.settle();
    await click(".review-settings-trigger");
    const model=view.document.querySelector(field)!;
    await chatControls(view).openModels(field);
    await click(field+" .account-option");
    expect(model.textContent).toContain("legacy / old");
    expect(model.textContent).not.toContain("hidden");
    expect(model.textContent).not.toContain("chat");
    expect(view.document.querySelector(".review-triage select")?.textContent).toContain("gone");
    expect(view.document.querySelector<HTMLButtonElement>(".editor-dialog-actions .primary")!.disabled).toBe(true);
    await click(field+" .model-option");
    await select(".review-triage select","example");
    await click(".editor-dialog-actions .primary");
    await click(".editor-dialog-actions .primary");
    expect(saves).toEqual([{previous,value:{reviewModel:"review",reviewProvider:"Pi",triageHost:"example"}}]);
    pending.resolve();
    await view.settle();
    expect(view.document.querySelector(".editor-dialog")).toBeNull();
    expect(view.document.querySelector(".approval-trigger")?.getAttribute("data-approval")).toBe("ask");
  } finally {view.dispose();}
});

test("Solid review settings retry reads, retain edits on a stale save, and confirm discard",async()=>{
  let reads=0,writes=0;
  const view=chatHarness({
    autoReviewConfig:async()=>{
      if (++reads===1) throw Error("read failed");
      return {reviewModel:"hidden",reviewProvider:"Pi",triageHost:""};
    },
    models:async()=>[{provider:"Pi",model:"hidden",hidden:true}],
    saveAutoReview:async()=>{writes++;throw Error("settings changed");},
  });
  const {click}=chatControls(view);
  try {
    await view.settle();
    await click(".review-settings-trigger");
    await click(".editor-fields [role=alert] button");
    expect(reads).toBe(2);
    expect(view.document.querySelector(".auto-review-config")?.textContent).toContain("選択は維持されます");
    await chatControls(view).openModels(".auto-review-config");
    await click(".auto-review-config .model-default");
    await click(".editor-dialog-actions .primary");
    expect(view.document.querySelector(".editor-dialog [role=alert]")?.textContent).toContain("settings changed");
    expect(view.document.querySelector(".auto-review-config")?.textContent).toContain("毎回手動");
    const cancel=()=>view.document.querySelector(".editor-dialog")!.dispatchEvent(new view.window.Event("cancel",{cancelable:true}));
    cancel();
    await view.settle();
    expect(view.document.querySelector(".editor-dialog-actions")?.textContent).toContain("変更を破棄");
    await click(".editor-dialog-actions button");
    expect(view.document.querySelector(".editor-dialog-actions .primary")).toBeTruthy();
    cancel();
    await view.settle();
    await click(".editor-dialog-actions button:last-child");
    expect(view.document.querySelector(".editor-dialog")).toBeNull();
    expect(writes).toBe(1);
  } finally {view.dispose();}
});

test("Solid access stays scoped to one composer and the command menu clears grants without sending",async()=>{
  let sent=0;
  const view=chatHarness({sendChat:async()=>{sent++;return "a";}});
  const {click,select}=chatControls(view);
  try {
    await view.settle();
    view.type("existing text");
    await click(".transcript-permission input");
    await select(".composer-commands select","/clear");
    expect(view.document.querySelector(".follow-transcript")).toBeNull();
    expect(view.document.querySelector("textarea")?.value).toBe("existing text");
    expect(view.document.querySelector(".fresh-session")).toBeTruthy();
    await click(".transcript-permission input");
    view.switchTo("b");
    await view.settle();
    expect(view.document.querySelector(".follow-transcript")).toBeNull();
    view.switchTo("a");
    await view.settle();
    expect(view.document.querySelector(".follow-transcript")).toBeNull();
    expect(view.document.querySelector("textarea")?.value).toBe("existing text");
    expect(sent).toBe(0);
  } finally {view.dispose();}
});

test("Solid chat opens the correct related thread, separates sharing from stopping work and pages incoming requests",async()=>{
  const shared={id:"sent",parent:"a",destination:"b",status:"completed",delivery:"pending",title:"sent",prompt:"check",
    created:1,started:2,finished:3,excerpt:null,truncated:false,model:{provider:"test",model:"chat"}} as const;
  const incoming={...shared,id:"in",parent:"b",destination:"a",title:"incoming",status:"queued",delivery:"none",started:null,finished:null} as const;
  const data=conversation("a");
  data.messages[0]!.requests=[shared];
  data.incomingRuns={items:[incoming],next:"older"};
  const opened:Parameters<ChatAPI["openRelated"]>[0][]=[];
  const stopped:Parameters<ChatAPI["stopThreadRun"]>[0][]=[];
  const view=chatHarness({
    conversations:async()=>data,
    openRelated:async input=>{opened.push(input);},
    stopThreadRun:async input=>{stopped.push(input);if (!input.notification) throw Error("already stopped");},
    incomingRunPage:async({before})=>({items:[{...incoming,id:before,title:before,status:"interrupted"}]}),
  });
  const {click}=chatControls(view);
  const sent='[data-direction="outgoing"] ',received='[data-direction="incoming"] ';
  try {
    await view.settle();
    expect(view.document.querySelector(sent+".related-state")?.textContent).toContain("結果の共有待ち");
    await click(sent+".related-open");
    await click(sent+".related-stop");
    await click(received+".related-open");
    await click(received+".related-stop");
    expect(opened).toEqual([
      {id:"meeting",thread:"a",parent:"a",destination:"b",run:"sent"},
      {id:"meeting",thread:"a",parent:"b",destination:"a",run:"in"},
    ]);
    expect(stopped).toEqual([{...opened[0],notification:true},{...opened[1],notification:false}]);
    expect(view.document.querySelector(received+"[role=alert]")?.textContent).toContain("already stopped");
    await click(received+"nav button:last-child");
    expect(view.document.querySelector(received+".related-row")?.textContent).toContain("older");
    expect(view.document.querySelector(received+".related-stop")).toBeNull();
    await click(received+"nav button");
    expect(view.document.querySelector(received+".related-row")?.textContent).toContain("incoming");
  } finally {view.dispose();}
});

test("Solid Bot history loads unanswered work details only on demand and retries a failed page",async()=>{
  const item={attempt:"new",started:1000,count:1,status:"failed"} as const;
  const calls:string[]=[];
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{scope:"agent",id:"bot",thread:"a"},configured:true}),
    conversations:async()=>({...conversation("a"),messages:[],agentThread:"a",noticeWork:{items:[item],next:"cursor"}}),
    noticeWorkPage:async({before})=>{
      calls.push(before);
      if (calls.length===1) throw Error("page unavailable");
      return {items:[{...item,attempt:"old",started:0}]};
    },
    chatOperations:async({attempt})=>{calls.push(attempt);return {items:[{position:1,name:"dahlia_guide",status:"completed"}]};},
  });
  const {click}=chatControls(view);
  const history='.related-chats[data-direction="history"] ';
  try {
    await view.settle();
    expect(view.document.querySelector(".work-toggle")).toBeNull();
    await click(history+".related-toggle");
    expect(view.document.querySelector(".work-toggle")?.getAttribute("aria-expanded")).toBe("false");
    expect(calls).toBeEmpty();
    await click(history+"nav button:last-child");
    expect(view.document.querySelector(history+"[role=alert]")?.textContent).toContain("page unavailable");
    await click(history+"[role=alert] button");
    expect(view.document.querySelector(".work-heading time")?.getAttribute("datetime")).toBe(new Date(0).toISOString());
    await click(history+".work-toggle");
    expect(view.document.querySelector(".chat-operation")).toBeTruthy();
    await click(history+"nav button");
    expect(view.document.querySelector(".chat-operation")).toBeNull();
    expect(calls).toEqual(["cursor","cursor","old"]);
  } finally {view.dispose();}
});

test("Solid new personal chat grants recent projects only for an explicit starter and never restores that grant from draft text",async()=>{
  const sent:Parameters<ChatAPI["sendChat"]>[0][]=[];
  let thread="draft:"+crypto.randomUUID();
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{scope:"personal",id:"",thread},configured:true}),
    conversations:async()=>({...conversation(""),messages:[],calendarEnabled:true}),
    refreshChat:async()=>({page:{...conversation(""),messages:[],calendarEnabled:true},threads:[],atCapacity:false}),
    sendChat:async input=>{sent.push(input);throw Error("offline");},
  });
  const {click}=chatControls(view);
  const organize=".starter-list button:last-child";
  try {
    await view.settle();
    const field=view.document.querySelector("textarea")!;
    field.focus();
    field.dispatchEvent(new view.window.Event("compositionstart",{bubbles:true}));
    view.type("あす");await view.settle();
    expect(view.document.querySelectorAll(".starter-list,.calendar-starters").length).toBe(0);
    expect(view.document.querySelector<HTMLButtonElement>(".composer-send")?.disabled).toBe(true);
    view.type("");field.dispatchEvent(new view.window.Event("compositionend",{bubbles:true}));await view.settle();
    await click(".calendar-starters button");
    expect(view.document.querySelector("textarea")!.value).toContain("明日");
    expect(view.document.querySelector(".project-scope")).toBeNull();
    view.type("");
    await click(organize);
    expect(view.document.querySelector(".project-scope")?.textContent).toContain("今回だけ");
    expect(view.document.querySelector(".composer-add")).toBeNull();
    expect(view.document.querySelector("input[type=file]")?.hasAttribute("disabled")).toBe(true);
    expect(sent).toBeEmpty();
    await click(".composer-send");
    expect(sent[0]).toMatchObject({scope:"personal",draft:thread,searchMeetings:"recentProjects"});
    expect(sent[0]?.external).toBeUndefined();
    expect(sent[0]?.thread).toBeUndefined();
    expect(view.document.querySelector(".project-scope")).toBeTruthy();
    await click(".project-scope button");
    await click(".composer-send");
    expect(sent[1]?.searchMeetings).toBeUndefined();
    view.type("");
    await click(organize);
    view.type(" /skill:other");
    expect(view.document.querySelector(".project-scope")).toBeNull();
    view.type("");
    await click(organize);
    const original=thread;
    thread="draft:"+crypto.randomUUID();
    view.notify("chatWindows");
    await view.settle();
    thread=original;
    view.notify("chatWindows");
    await view.settle();
    expect(view.document.querySelector("textarea")!.value).toContain("直近30日");
    expect(view.document.querySelector(".project-scope")).toBeNull();
    await click(".composer-send");
    expect(sent[2]?.searchMeetings).toBeUndefined();
  } finally {view.dispose();}
});

test("Solid meeting starters draft questions without enabling project access or sending",async()=>{
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{id:"meeting",thread:""},configured:true}),
    conversations:async()=>({...conversation(""),messages:[],calendarEnabled:true}),
  });
  try {
    await view.settle();
    expect(view.document.querySelector(".calendar-starters")).toBeNull();
    await chatControls(view).click(".starter-list button");
    expect(view.document.querySelector("textarea")!.value).toStartWith("/skill:meeting-reviewer ");
    expect(view.document.querySelector(".project-scope")).toBeNull();
    expect(view.document.activeElement).toBe(view.document.querySelector("textarea")!);
  } finally {view.dispose();}
});

test("Solid worker status preserves the task revision, separates settlement from resolution and permits replies after completion",async()=>{
  const worker:NonNullable<Conversation["threads"][number]["worker"]>={id:"job",status:"running",revision:4,seen:false,notice:"question",placement:"active",resolution:null};
  const data=()=>({...conversation("a"),agentThread:"b",workerLimit:"ask" as const,threads:[{id:"a",title:"task",archived:false,worker:{...worker}}]});
  const changes:unknown[]=[];
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{id:"bot",thread:"a",scope:"agent"},configured:true}),
    conversations:async()=>data(),
    changeTask:async input=>{changes.push(input);},
    moveWorker:async input=>{changes.push(input);},
    resolveTask:async input=>{changes.push(input);if (input.resolution==="dismissed") throw Error("stale task");},
  });
  const {click,select}=chatControls(view);
  const target={agent:"bot",id:"job",revision:4,placement:"active"};
  const update=async()=>{
    view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent:"bot",result:true}}));
    await view.settle();
  };
  try {
    await view.settle();
    view.type("follow up");
    expect(view.document.querySelector<HTMLButtonElement>(".composer-send")!.disabled).toBe(true);
    await click(".worker-status button");
    await select(".task-resolution select","dismissed");
    expect(view.document.querySelector(".worker-status [role=alert]")?.textContent).toContain("stale task");
    expect(changes).toEqual([{...target,settled:true},{...target,status:"running",expected:null,resolution:"dismissed"}]);
    worker.placement="settling";worker.revision++;
    await update();
    expect(view.document.querySelector(".worker-status button")?.textContent).toContain("移動を取り消す");
    await click(".worker-status button");
    await select(".task-resolution select","done");
    expect(changes.slice(2)).toEqual([{...target,revision:5,placement:"settling",settled:false},
      {...target,status:"running",revision:5,placement:"settling",expected:null,resolution:"done"}]);
    worker.status="completed";worker.resolution="done";worker.revision++;
    await update();
    expect(view.document.querySelector<HTMLButtonElement>(".composer-send")!.disabled).toBe(false);
    expect(view.document.querySelector(".worker-status button")?.textContent).toContain("チャットに戻す");
    await select(".task-resolution select","");
    expect(changes.slice(4)).toEqual([{...target,status:"completed",revision:6,placement:"settling",expected:"done",resolution:null}]);
    worker.notice="report";worker.revision++;
    await update();
    expect(changes.slice(5)).toEqual([{agent:"bot",id:"job",revision:7,action:"seen"}]);
  } finally {view.dispose();}
});

test("Solid model favorites track provider IDs and other windows, keep hidden entries out and never change the selected model",async()=>{
  const options=[{provider:"test",model:"chat"},{provider:"second",model:"chat"},{provider:"second",model:"hidden",hidden:true}];
  const changes:unknown[]=[];
  const view=chatHarness({models:async()=>options,changeChatDraft:async input=>{changes.push(input.change);}});
  const {click,openModels}=chatControls(view);
  const storage=view.window.localStorage;
  const key="dahlia.starredModels";
  const labels=()=>Array.from(view.document.querySelectorAll(".model-option"),row=>row.getAttribute("aria-description"));
  try {
    await view.settle();
    storage.setItem(key,'["second/hidden"]');
    await openModels();
    expect(labels()).toEqual(["test / chat"]);
    await click('.account-option[aria-label="second"]');
    expect(labels()).toEqual(["second / chat"]);
    await click(".model-star");
    expect(JSON.parse(storage.getItem(key)!)).toEqual(["second/hidden","second/chat"]);
    await click(".favorite-filter");
    expect(labels()).toEqual(["test / chat","second / chat"]);
    await click('.model-star[aria-pressed="true"]');
    expect(labels()).toEqual(["test / chat"]);
    storage.setItem(key,'["second/chat"]');
    view.window.dispatchEvent(new view.window.Event("storage"));
    await view.settle();
    expect(labels()).toEqual(["test / chat","second / chat"]);
    expect(changes).toBeEmpty();
    await click('.model-option[aria-description="second / chat"]');
    expect(changes).toEqual([{action:"model",choice:{provider:"second",model:"chat"}}]);
  } finally {view.dispose();}
});

test("Solid model search limits the list, respects IME confirmation and sends only the Bot model edit with the previous choice",async()=>{
  const previous={provider:"test",model:"v0",thinking:"low" as const};
  const saved:Parameters<ChatAPI["saveAgentModels"]>[0][]=[];
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{scope:"agent",id:"bot",thread:"a"},configured:true}),
    conversations:async()=>({...conversation("a"),choice:previous}),
    models:async()=>Array.from({length:45},(_,n)=>({provider:"test",model:"v"+n,levels:["low","high"]})),
    saveAgentModels:async input=>{saved.push(input);return input.id;},
    changeChatDraft:async()=>{throw Error("unexpected draft edit");},
  });
  const {click,openModels}=chatControls(view);
  try {
    await view.settle();
    await openModels();
    await click(".account-option");
    expect(view.document.querySelectorAll(".model-option")).toHaveLength(40);
    await click(".chat-model-rows > button:last-child");
    expect(view.document.querySelectorAll(".model-option")).toHaveLength(45);
    const search=view.document.querySelector<HTMLInputElement>(".chat-model-heading input")!;
    search.value="Ｖ４３";
    search.dispatchEvent(new view.window.Event("input",{bubbles:true}));
    await view.settle();
    expect(view.document.querySelectorAll(".model-option")).toHaveLength(1);
    for (const isComposing of [true,false]) {
      expect(saved).toBeEmpty();
      search.dispatchEvent(new view.window.KeyboardEvent("keydown",{key:"Enter",bubbles:true,isComposing}));
      await view.settle();
    }
    expect(saved).toEqual([{id:"bot",unattended:{expected:previous,choice:{provider:"test",model:"v43"}}}]);
  } finally {view.dispose();}
});

test("Solid favorites do not report success on a failed write, and a retry preserves favorites outside the visible catalog",async()=>{
  const window=new Window();
  const storage=window.localStorage;
  let full=true;
  const view=chatHarness({},new Proxy(storage,{get(target,key){
    if (key==="setItem" && full) return ()=>{throw Error("storage full");};
    return Reflect.get(target,key);
  }}));
  const {click,openModels}=chatControls(view);
  const key="dahlia.starredModels";
  try {
    await view.settle();
    storage.setItem(key,'["another/provider"]');
    await openModels();
    await click(".model-star");
    expect(view.document.querySelector(".chat-model-rows [role=alert]")?.textContent).toContain("保存できません");
    expect(view.document.querySelector(".model-star")?.getAttribute("aria-pressed")).toBe("false");
    full=false;
    await click(".model-star");
    expect(view.document.querySelector(".chat-model-rows [role=alert]")).toBeNull();
    expect(JSON.parse(storage.getItem(key)!)).toEqual(["another/provider","test/chat"]);
  } finally {view.dispose();window.close();}
});

test("Solid thread actions retain a failed rename, block shortcuts while editing and restore archived chats separately",async()=>{
  const data=conversation("a");
  data.threads[0]!.last=17;
  const calls:unknown[]=[];
  const view=chatHarness({
    conversations:async()=>data,
    selectWindowChat:async input=>{calls.push(input);return false;},
    updateThread:async input=>{calls.push(input);if (input.title) throw Error("save failed");},
    placeThreads:async input=>{calls.push(input);return ["a"];},
  });
  const {click}=chatControls(view);
  const action=(label:string)=>click('.thread-bar button[aria-label="'+label+'"]');
  try {
    await view.settle();
    await action("会話名を変更");
    const input=view.document.querySelector<HTMLInputElement>(".thread-bar input")!;
    input.value="edited";
    input.dispatchEvent(new view.window.Event("input",{bubbles:true}));
    view.changes.dispatchEvent(new Event("newChat"));
    await view.settle();
    await action("保存");
    expect(view.document.querySelector("[role=alert]")?.textContent).toContain("save failed");
    expect(input.value).toBe("edited");
    input.dispatchEvent(new view.window.KeyboardEvent("keydown",{key:"Escape",isComposing:true,bubbles:true}));
    await view.settle();
    expect(input.isConnected).toBe(true);
    await action("キャンセル");
    await action("対応済みにする");
    expect(calls).toEqual([{id:"meeting",thread:"a",title:"edited"},{id:"meeting",threads:[{id:"a",last:17}],settled:true}]);
    data.threads[0]!.archived=true;
    view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"conversation",target:{id:"meeting"}}}));
    await view.settle();
    await action("復元");
    expect(calls[2]).toEqual({id:"meeting",thread:"a",archived:false});
  } finally {view.dispose();}
});

test("a detached search hit moves only history, keeping IME and rename edits even on repeated jumps",async()=>{
  let position:number|undefined;
  const page=(before?:number)=>({...conversation("a"),last:before ? before-1 : 90,
    failure:{attempt:"last",status:"failed" as const}});
  let drafts=0,skipped:string|undefined;
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{id:"meeting",thread:"a",position},configured:true}),
    chatOutbox:async()=>({queue:{skipped,items:[{id:"queued",request:{id:"meeting",thread:"a",prompt:"next",expected:{provider:"test",model:"chat"}}}]}}),
    chatDraft:async()=>{drafts++;return {images:[],references:[]};},
    conversations:async input=>page(input.before),
    refreshChat:async input=>({page:page(input.before),threads:[],atCapacity:false}),
  });
  const {document,window,notify,settle,type}=view;
  Object.assign(window.HTMLElement.prototype,{scrollIntoView(){}});
  const {click}=chatControls(view);
  try {
    await settle();
    expect(document.querySelector(".chat-failure")).toBeTruthy();
    type("訪問");await settle();
    const field=document.querySelector<HTMLTextAreaElement>(".composer textarea")!;
    field.dispatchEvent(new window.Event("compositionstart",{bubbles:true}));
    type("訪問さき");
    position=37;
    notify("chatWindows");await settle();
    expect(document.querySelector(".chat article[data-match]")?.textContent).toContain("answer a");
    expect(document.querySelector(".chat-failure")?.textContent).toContain("送信を保留");
    skipped="last";notify("outbox");await settle();
    expect(document.querySelector(".chat-failure")).toBeNull();
    expect(document.activeElement===field).toBe(true);
    expect(document.querySelector<HTMLTextAreaElement>(".composer textarea")?.value).toBe("訪問さき");
    type("訪問先");
    field.dispatchEvent(new window.Event("compositionend",{bubbles:true}));await settle();
    await click(".chat-pages button:last-child");
    notify("preferences");await settle();
    expect(document.querySelector(".chat article[data-match]")).toBeNull();
    await click('.thread-bar [aria-label="会話名を変更"]');
    const title=document.querySelector<HTMLInputElement>('.thread-bar input')!;
    title.value="編集中";title.dispatchEvent(new window.Event("input",{bubbles:true}));
    notify("chatWindows");await settle();
    expect(document.querySelector(".chat article[data-match]")?.textContent).toContain("answer a");
    expect(document.querySelector<HTMLInputElement>(".thread-bar input")?.value).toBe("編集中");
    expect(document.querySelector<HTMLTextAreaElement>(".composer textarea")?.value).toBe("訪問先");
    expect(drafts).toBe(1);
  } finally {view.dispose();}
});

test("Solid history ignores stale searches, advances by raw hits and opens a matched position in the current thread",async()=>{
  const delayed=Promise.withResolvers<Awaited<ReturnType<ChatAPI["searchChats"]>>>();
  const hit={target:{id:"meeting"},thread:"a",title:"a",archived:false,updated:100,position:37,excerpt:"質問に一致",matchText:"質問"};
  const requests:Parameters<ChatAPI["searchChats"]>[0][]=[];
  const selected:Parameters<ChatAPI["selectWindowChat"]>[0][]=[];
  const view=chatHarness({
    searchChats:async input=>{
      requests.push(input);
      if (input.query==="old") return delayed.promise;
      return input.offset ? {items:[{...hit,thread:"b",position:21}],more:false} : {items:[hit,hit],more:true};
    },
    selectWindowChat:async input=>{selected.push(input);return true;},
  });
  const {click}=chatControls(view);
  try {
    await view.settle();
    await click(".history-trigger");
    const input=view.document.querySelector<HTMLInputElement>(".thread-search input")!;
    for (const word of ["old"," 質問 "]) {
      input.value=word;
      input.dispatchEvent(new view.window.Event("input",{bubbles:true}));
      await view.settle();await Bun.sleep(180);await view.settle();
    }
    delayed.resolve({items:[],more:false});
    await view.settle();
    expect(view.document.querySelectorAll(".thread-option")).toHaveLength(1);
    expect(view.document.querySelector("mark")?.textContent).toBe("質問");
    await click(".thread-more");
    expect(requests.at(-1)).toEqual({query:"質問",surface:"history",target:{id:"meeting"},offset:2});
    expect(view.document.querySelectorAll(".thread-option")).toHaveLength(2);
    const enter=(isComposing:boolean)=>input.dispatchEvent(new view.window.KeyboardEvent("keydown",{key:"Enter",bubbles:true,isComposing}));
    enter(true);
    expect(selected).toBeEmpty();
    enter(false);
    await view.settle();
    expect(selected).toEqual([{thread:"a",position:37}]);
    expect(view.document.querySelector(".thread-picker")).toBeNull();
  } finally {view.dispose();}
});

test("Solid history limits initial rows, excludes active work from a range and preserves selection after a failed move",async()=>{
  const data=conversation("a");
  data.threads=Array.from({length:31},(_,index)=>({id:String(index),title:"row "+index,last:index+1,archived:index===30,
    activity:index===1 ? "running" : undefined,unreadReply:index===1 ? "attempt" : undefined}));
  const calls:Parameters<ChatAPI["placeThreads"]>[0][]=[];
  const view=chatHarness({
    conversations:async()=>data,
    placeThreads:async input=>{calls.push(input);if (calls.length===1) throw Error("busy");return [];},
  });
  const {click}=chatControls(view);
  const rows=()=>view.document.querySelectorAll('[data-group="chat"] [data-choice].row');
  try {
    await view.settle();
    await click(".history-trigger");
    expect(rows()).toHaveLength(25);
    expect(rows()[1]!.querySelector('[aria-label="未読"]')).toBeTruthy();
    expect(view.document.querySelector('[data-group="archived"] .thread-place')).toBeNull();
    await click(".thread-more");
    expect(rows()).toHaveLength(30);
    for (const index of [0,2]) {
      rows()[index]!.dispatchEvent(new view.window.MouseEvent("click",{bubbles:true,metaKey:index===0,shiftKey:index===2}));
      await view.settle();
    }
    expect(view.document.querySelectorAll('[data-marked="true"]')).toHaveLength(3);
    await click(".thread-actions button:last-child");
    expect(calls[0]).toEqual({id:"meeting",threads:[{id:"0",last:1},{id:"2",last:3}],settled:true});
    expect(view.document.querySelector(".thread-directory [role=alert]")?.textContent).toContain("busy");
    rows()[0]!.dispatchEvent(new view.window.KeyboardEvent("keydown",{key:"Enter",metaKey:true,bubbles:true}));
    await view.settle();
    expect(calls[1]).toEqual(calls[0]);
    expect(view.document.querySelector(".thread-actions")).toBeNull();
    expect(view.document.querySelector(".thread-directory [role=alert]")?.textContent).toContain("選択し直して");
  } finally {view.dispose();}
});

test("Solid Bot starters follow the tool policy, fill a draft once and cancel only the scheduled greeting",async()=>{
  const calls:unknown[]=[];
  const data=()=>({...conversation("a"),agentThread:"a",messages:[],greetingStatus:calls.length ? undefined : "pending" as const});
  const view=chatHarness({
    windowChat:async()=>({workspace:"workspace",location:{scope:"agent",id:"bot",thread:"a"},configured:true,
      agent:{id:"bot",name:"Akari",soul:"# Name\n\n議事録担当",memory:"",dreaming:false,revision:1,paused:false,
        skills:["action-items","meeting-search"],workerDenied:["schedule"]}}),
    conversations:async()=>data(),refreshChat:async()=>({page:data(),threads:[],atCapacity:false,agentThread:"a"}),
    cancelGreeting:async input=>{calls.push(input);},sendChat:async input=>{calls.push(input);return "a";},
  });
  const {click}=chatControls(view);
  try {
    await view.settle();
    const welcome=view.document.querySelector(".agent-welcome")!;
    expect(welcome.textContent).toContain("Akari");
    expect(welcome.querySelector("p")?.textContent).toBe("議事録担当");
    expect(welcome.textContent).toContain("今日が期限");
    expect(welcome.textContent).not.toContain("平日9時");
    await click(".agent-welcome .starter-list button:last-child");
    expect(view.document.querySelector("textarea")!.value).toContain("今日が期限");
    expect(view.document.querySelector(".agent-welcome button")).toBeNull();
    expect(calls).toBeEmpty();
    await click(".chat-running button");
    expect(calls).toEqual([{id:"bot",thread:"a"}]);
    expect(view.document.querySelector(".chat-running")).toBeNull();
    expect(view.document.querySelector("textarea")!.value).toContain("今日が期限");
  } finally {view.dispose();}
});

test("Solid history loads helpers only when expanded and opens their parent in the right thread",async()=>{
  const item={id:"helper",title:"調査",status:"completed",delivery:"received",created:1,started:2,finished:3,
    prompt:"question",summary:null} as const;
  const requests:string[]=[];
  const view=chatHarness({
    conversations:async()=>{
      const data=conversation("a");
      data.threads[1]!.hasHelpers=true;
      return data;
    },
    delegationPage:async({thread})=>{requests.push("page "+thread);return {items:[item]};},
    delegationDetails:async({thread,task})=>{
      requests.push("detail "+thread+" "+task);
      return {...item,provider:"demo",model:"local",excerpt:"result",truncated:false,answerPages:1};
    },
    selectWindowChat:async({thread})=>{requests.push("open "+thread);return true;},
  });
  const {click}=chatControls(view);
  try {
    await view.settle();
    await click(".history-trigger");
    expect(requests).toBeEmpty();
    await click(".helper-branch .related-toggle");
    await click(".helper-branch .helper-open");
    expect(view.document.querySelector(".helper-answer p")?.textContent).toBe("result");
    await click(".helper-back");
    expect(requests).toEqual(["page b","detail b helper","open b"]);
    expect(view.document.querySelector(".thread-picker,.helper-reader")).toBeNull();
  } finally {view.dispose();}
});

type MainProps=Parameters<typeof Fixture.mountMain>[0];
type MainAPI=MainProps["api"];
const dictionaryStatus=()=>({
  active:{user:null,system:null},selected:{user:null,system:null},revision:"initial",entries:0,invalid:false,
  releases:[],cached:true,progress:{rebuilding:false,remaining:0,failed:0},
});
const entry=(id:string)=>({id,title:id,created:1});
const detail=(id:string)=>({workspace:"workspace",meeting:{...entry(id),note:"note "+id},shots:[],recordings:[],errors:[]});

function mainHarness(overrides:Partial<MainAPI>={},journal?:string,recover:MainProps["recover"]=async()=>{},watch?:{width:number;place?:string}) {
  const window=new Window();
  const {document,localStorage}=window;
  Object.defineProperty(window.navigator,"languages",{value:["ja-JP"]});
  if (watch) Object.defineProperty(window,"innerWidth",{value:watch.width});
  if (watch?.place) window.sessionStorage.setItem("dev-place:workspace",watch.place);
  if (journal) localStorage.setItem("pending-edit:workspace",journal);
  const changes=new EventTarget();
  const {mountMain,flush,setLanguage}=fixture(window);
  setLanguage("ja");
  const reads:Parameters<MainAPI["readLibraryPage"]>[0][]=[];
  const released:string[]=[];
  const api:MainAPI={
    ...automationDefaults,
    inboxCounts:async()=>({total:0,byAgent:{}}),inbox:async()=>({tasks:[],schedules:[],reminders:[],pendingRecordings:0}),
    inboxItems:async()=>({items:[]}),decideItem:async()=>{},replyTask:async()=>{},cancelQueuedRequest:async()=>{},
    openIntakeItem:async()=>{},assignTask:async()=>{throw Error("Unexpected task");},
    agentEvents:async()=>({events:[]}),agentSignal:async()=>{throw Error("Unexpected signal");},closeAgentSignal:async()=>{},
    agentSkills:async()=>({folder:"",path:"",items:[],skipped:[]}),openAgentSkills:async()=>{},
    agentHome:async()=>({views:[],revision:"1",conflicts:[]}),agentViewCatalog:async()=>({views:[],revision:"1"}),
    showAgentView:async()=>{},registerView:async()=>{},revealAgent:async()=>{},launchAgentView:async()=>{},
    agentFile:async()=>null,copyAgentLink:async()=>{},
    agentProfile:async()=>{throw Error("Unexpected Bot read");},removeAgent:async()=>{throw Error("Unexpected Bot removal");},
    reviewAgentPackage:async()=>null,discardAgentPackage:async()=>{},previewAgentFile:async()=>null,
    importAgentPackage:async()=>{throw Error("Unexpected Bot import");},exportAgentPackage:async()=>false,
    saveAgentIdentity:async({id})=>id,agentRoster:async()=>[],agentModels:async()=>({unattended:null,intake:null}),saveAgent:async()=>{throw Error("Unexpected Bot creation");},
    eventMeeting:async()=>{throw Error("Unexpected link");},autoRecord:async()=>{},unlinkEvent:async()=>{},linkedAttendees:async()=>[],openEvent:async()=>{},joinEvent:async()=>{},
    joinAndRecord:async()=>{throw Error("Unexpected join");},openCalendarPage:async()=>{},
    eventPreview:async()=>({location:"",participants:"",description:""}),respondEvent:async()=>{throw Error("Unexpected response");},
    upcoming:async()=>({events:[],missing:[]}),openCalendarSource:async()=>{},meetingApplications:async()=>[],
    macCalendars:async()=>[],googleCalendars:async()=>[],googleStatus:async()=>({configured:false,drive:false,calendar:false}),
    connectGoogle:async()=>{throw Error("Unexpected Google connection");},cancelGoogle:async()=>{},disconnectGoogle:async()=>{},
    locateLine:async()=>null,lines:async()=>({lines:[]}),confirmed:async()=>({lines:[],earlier:false,newer:false}),confirmedHead:async()=>0,
    correctLine:async()=>{},dismissMeetingError:async()=>{},captions:async()=>({}),transcribe:async()=>{},restoreTranscript:async()=>{},
    permissions:async()=>{throw Error("Unexpected permissions check");},requestPermission:async()=>{throw Error("Unexpected prompt");},
    openPrivacy:async()=>{},startMicrophoneTest:async()=>{},microphoneTestStatus:async()=>null,stopMicrophoneTest:async()=>{},
    captionLanguages:async()=>({speech:"installed"}),
    speechCatalog:async()=>{throw Error("Unexpected language request");},cancel:async()=>{},
    capture:async()=>{},deleteShots:async()=>{},imageText:async()=>"",annotate:async()=>{},controlImageJob:async()=>{},removeImageAnalysis:async()=>{},
    editImage:async()=>"",copySummary:async()=>{},exportImage:async()=>false,
    microphones:async()=>[],setInputVolume:async()=>{},openSoundInput:async()=>{},changeInput:async()=>{},
    captureWindows:async()=>[],startAutomatic:async()=>{},stopAutomatic:async()=>{},
    record:async()=>{throw Error("Unexpected recording");},stop:async()=>{},resumeInput:async()=>{},inputLevels:async()=>({}),changeCaptions:async()=>{},
    liveCanvas:async()=>{throw Error("Unexpected delivery change");},interruptCanvas:async()=>{},
    pendingRecordings:async()=>({items:[],more:false}),dismissTranscription:async()=>{},
    activity:async()=>({summaries:[],titles:{}}),
    settings:async()=>({preferences:defaultPreferences,version:"test"}),configure:async()=>{},
    gatewayLogin:async()=>{},gatewayLogout:async()=>{},gatewayRefresh:async()=>[],gatewayServices:async()=>{},
    discoverMcp:async()=>[],importCandidates:async()=>[],importDraft:async()=>{throw Error("Unexpected MCP draft");},
    setSkillPolicy:async()=>{},skillVersion:async()=>{throw Error("Unexpected skill lookup");},
    piLaunchSettings:async()=>({revision:"first",registry:"",variables:[]}),changePiLaunch:async()=>{throw Error("Unexpected change");},
    chatPlugins:async()=>[],inspectPlugin:async()=>{throw Error("Unexpected plugin");},installPlugin:async()=>[],cancelPlugin:async()=>{},changePlugin:async()=>[],
    webSettings:async()=>({revision:"first",installed:false,search:false,configured:[]}),changeWebAccess:async()=>{throw Error("Unexpected web change");},cancelWebInstall:async()=>{},
    mcpConfig:async()=>({registration:"fixture"}),
    diagnosticLog:async()=>null,clearDiagnosticLog:async()=>({revision:1,temporary:false,entries:[]}),copyDiagnosticLog:async()=>{},
    startAudioUsage:async()=>{},stopAudioUsage:async()=>{},audioUsage:async()=>null,
    searchDictionaries:async()=>dictionaryStatus(),refreshSearchCatalog:async()=>({cached:true,releases:[]}),
    searchIndexProgress:async()=>dictionaryStatus().progress,changeSearchDictionary:async()=>{},cancelSearchDictionary:async()=>{},showSearchDictionary:async()=>{},
    rankingSample:async()=>null,measureRanking:async()=>({status:"empty"}),forgetRankingSample:async()=>{},cancelRanking:async()=>{},
    backups:async()=>[],backup:async()=>"local",showBackup:async()=>{},trashBackup:async()=>{},exportBackup:async()=>false,
    inspectBackup:async()=>null,keepBackup:async()=>{},importBackup:async()=>0,cancelBackup:async()=>{},
    remoteBackups:async()=>[],uploadBackup:async()=>{},removeRemoteBackup:async()=>{},
    storageAccounts:async()=>[],changeVolume:async()=>{},cancelVolumeSignIn:async()=>{},
    signedIn:async()=>[],signIn:async()=>{},signOut:async()=>{},cancelSignIn:async()=>{},
    changeModelKey:async()=>{},setProviderPreference:async({value})=>value,
    connections:async()=>({accounts:[],models:[],servers:[],linked:false,link:"",unavailable:{}}),
    settingsModels:async()=>({models:[],keyProviders:[]}),summaryDriveAccount:async()=>"",cancelSummaryDriveLogin:async()=>{},
    switchProfile:async()=>null,setSummaryDrive:async({email})=>email,
    chatFileLocations:async()=>[],chooseChatLocation:async()=>[],changeChatLocation:async()=>[],
    summarizeMany:async()=>{},dismissSummaryTask:async()=>{},stopBatch:async()=>{},dismissBatch:async()=>{},
    reviewMeetings:async({ids})=>ids.map(id=>({...entry(id),favorite:false,trashed:false,projectId:null})),
    pendingChatReviews:async()=>[],takeAgentChat:async()=>null,updateStatus:async()=>"idle",checkForUpdates:async()=>{},
    ...chatDefaults(),copyChatText:async()=>{},chatWindows:async()=>[],reclaimChat:async()=>{},openChatWindow:async()=>{},
    mainChat:async location=>({workspace:"workspace",location,configured:true,detached:false}),
    organize:async()=>{},organizeMeetings:async()=>{},searchTags:async()=>({items:[],more:false}),
    overview:async()=>({projects:[],calendarEnabled:false,calendarSource:"mac",joinPlan:{capture:"off",liveCanvas:false},
      generation:{summaryStyle:"standard",chatConfigured:false,summaryConfigured:false,summaryImages:false}}),
    reviewSummaryImages:async()=>{throw Error("Unexpected image review");},previewSummaryImage:async()=>"",generate:async()=>"",
    previewSummaryDrive:async()=>{throw Error("Unexpected Drive preview");},uploadSummaryDrive:async()=>{},shareSummary:async()=>"",
    copy:async()=>{},saveExport:async()=>false,saveDocument:async()=>({current:null,body:"",history:[]}),summaryFile:async()=>null,saveSummaryFile:async()=>null,
    forgetSummaryFile:async()=>{},openSummaryFile:async()=>{},
    document:async()=>({current:null,body:"",history:[]}),openViewLink:async()=>{},copyCanvasLink:async()=>{},
    project:async()=>"",removeProject:async()=>{},pinProject:async()=>{},projectActivity:async()=>[],projectMonth:async()=>[],
    recents:async()=>({meetings:[],projects:[]}),storageBytes:async()=>null,projectMeetings:async()=>({items:[],more:false}),
    draft:async()=>detail("draft"),edit:async()=>{},meeting:async({id})=>detail(id),image:async()=>"",restoreNoteCopy:async()=>({status:"invalidFormat"}),
    releaseLibraryPage:async({token})=>{released.push(token);},
    ...overrides,
    readLibraryPage:async input=>{
      reads.push(input);
      if (overrides.readLibraryPage) return overrides.readLibraryPage(input);
      return {version:1,snapshot:{items:[entry("a"),entry("b")],more:false}};
    },
  };
  const dispose=mountMain({api,changes,recover,watch:!!watch});
  const settle=async(delay=0)=>{
    for (let i=0;i<6;i++) {await Promise.resolve();flush();}
    await Bun.sleep(delay);
    for (let i=0;i<6;i++) {await Promise.resolve();flush();}
  };
  return {window,document,localStorage,changes,reads,released,settle,setLanguage,dispose:()=>{dispose();window.close();}};
}

test("Solid main waits for durable recovery, protects newer journals and subscribes only after a successful retry",async()=>{
  const journal=JSON.stringify(detail("a").meeting);
  const delayed=Promise.withResolvers<void>();
  const calls:unknown[]=[];
  const view=mainHarness({},journal,async input=>{calls.push(input);if (calls.length===1) await delayed.promise;});
  const {document,localStorage,reads,released,settle}=view;
  const key="pending-edit:workspace";
  try {
    await settle();
    expect(reads).toBeEmpty();
    expect(localStorage.getItem(key)).toBe(journal);
    delayed.reject(Error("disk full"));
    await settle();
    expect(document.querySelector('[role="alert"]')?.textContent).toContain("disk full");
    const form=document.querySelector("form")!;
    localStorage.setItem(key,"new edit");
    form.dispatchEvent(new view.window.Event("submit",{bubbles:true,cancelable:true}));
    await settle();
    expect(localStorage.getItem(key)).toBe("new edit");
    expect(calls).toHaveLength(1);
    localStorage.setItem(key,journal);
    form.dispatchEvent(new view.window.Event("submit",{bubbles:true,cancelable:true}));
    await settle(10);
    expect(calls).toEqual([0,1].map(()=>({workspace:"workspace",page:detail("a").meeting})));
    expect(localStorage.getItem(key)).toBeNull();
    expect(reads.map(row=>row.slot)).toEqual(["directory"]);
    expect(document.querySelectorAll(".meeting-row")).toHaveLength(2);
  } finally {view.dispose();}
  expect(released).toEqual([reads[0]!.token]);
});

test("Solid startup retries only cleanup once recovery was committed and keeps replacement drafts",async()=>{
  const key="pending-edit:workspace";
  const journal=JSON.stringify(detail("a").meeting);
  const delayed=Promise.withResolvers<void>();
  let calls=0;
  const view=mainHarness({},journal,async()=>{calls++;await delayed.promise;});
  const {document,localStorage,reads,settle}=view;
  try {
    await settle();
    localStorage.setItem(key,"new edit");
    delayed.resolve();await settle();
    expect(document.querySelector(".recovery-sheet")?.textContent).toContain("会議は保存済み");
    expect(document.querySelector(".recovery-sheet textarea")).toBeNull();
    const retry=document.querySelector<HTMLButtonElement>(".recovery-sheet button")!;
    retry.click();await settle();
    expect(localStorage.getItem(key)).toBe("new edit");
    expect(reads).toBeEmpty();
    localStorage.setItem(key,journal);
    retry.click();await settle(10);
    expect(calls).toBe(1);
    expect(localStorage.getItem(key)).toBeNull();
    expect(reads.map(row=>row.slot)).toEqual(["directory"]);
  } finally {view.dispose();}
});

test("changing display language keeps collapsed meeting groups and updates the open meeting in place",async()=>{
  const today=Date.now();
  const view=mainHarness({
    readLibraryPage:async()=>({version:1,snapshot:{items:[{...entry("today"),created:today},entry("old")],more:false}}),
  });
  const {document,settle,setLanguage,reads}=view;
  const groups=()=>Array.from(document.querySelectorAll<HTMLButtonElement>(".meeting-section h3 button"));
  try {
    await settle(10);
    document.querySelectorAll<HTMLButtonElement>(".meeting-row .row")[1]!.click();await settle(10);
    const title=document.querySelector(".meeting-title");
    const [recent,old]=groups();
    recent!.click();await settle();
    const count=reads.length;
    setLanguage("en");await settle();
    expect(groups()[0]?.textContent).toContain("Today");
    expect(groups()[0]?.getAttribute("aria-expanded")).toBe("false");
    expect(groups()[1]===old).toBe(true);
    expect(document.querySelectorAll(".meeting-row")).toHaveLength(1);
    expect(document.querySelector(".meeting-header time")?.textContent).toBe(new Date(1).toLocaleString("en",{dateStyle:"medium",timeStyle:"short"}));
    old!.click();await settle();
    setLanguage("ja");await settle();
    expect(groups()[0]===recent).toBe(true);
    expect(document.querySelectorAll(".meeting-row")).toHaveLength(0);
    expect(document.querySelector(".meeting-title")===title).toBe(true);
    expect(reads).toHaveLength(count);
  } finally {view.dispose();}
});

test("resizing across the sidebar breakpoint keeps the meeting and restores the wide layout choice",async()=>{
  const view=mainHarness();
  const {document,window,settle,released}=view;
  const resize=async(width:number)=>{window.happyDOM.setInnerWidth(width);await settle(10);};
  const toggle=async()=>{document.querySelector<HTMLButtonElement>(".window-navigation button")!.click();await settle(10);};
  try {
    await settle(10);
    document.querySelector<HTMLButtonElement>(".meeting-row .row")!.click();
    await settle(10);
    const title=document.querySelector(".meeting-title");
    expect(title).toBeTruthy();
    const count=released.length;
    await resize(650);
    expect(!!document.querySelector("aside")).toBe(false);
    expect(released.length).toBe(count+1);
    await toggle();
    await resize(620);
    expect(document.querySelector("aside")).toBeTruthy();
    await toggle();
    await resize(651);
    expect(document.querySelector("aside")).toBeTruthy();
    await toggle();
    await resize(600);await resize(900);
    expect(!!document.querySelector("aside")).toBe(false);
    expect(document.querySelector(".meeting-title")===title).toBe(true);
  } finally {view.dispose();}
});

test("Solid compact navigation closes the sidebar after selection and keeps its tab on history travel",async()=>{
  const view=mainHarness({},undefined,undefined,{width:650});
  const {document,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(10);};
  const toggle='.window-navigation button:first-child';
  try {
    await settle(10);
    expect(document.querySelector("aside")).toBeNull();
    await click(toggle);
    await click(".meeting-row .row");
    expect(document.querySelector("aside")).toBeNull();
    expect(document.querySelector(".meeting-title")).toBeTruthy();
    await click('.window-navigation [aria-label="個人チャット"]');
    await click(toggle);
    expect(document.querySelector("#sidebar-chat[aria-selected=true]")).toBeTruthy();
    await click("#sidebar-projects");
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector("aside")).toBeNull();
    await click(toggle);
    expect(document.querySelector("#sidebar-projects[aria-selected=true]")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid dev reload keeps the active meeting tab in the same workspace only after a safe reload",async()=>{
  const view=mainHarness({},undefined,undefined,{width:900});
  const key="dev-place:workspace";
  const reload=()=>view.changes.dispatchEvent(new Event("canReload",{cancelable:true}));
  let place:string;
  try {
    await view.settle(10);
    view.document.querySelector<HTMLButtonElement>(".meeting-row .row")!.click();await view.settle();
    view.window.dispatchEvent(new view.window.KeyboardEvent("keydown",{key:"6",metaKey:true}));await view.settle();
    const search=view.document.querySelector<HTMLInputElement>("#search")!;
    search.focus();
    search.dispatchEvent(new view.window.Event("compositionstart",{bubbles:true}));
    search.value="ほうもん";
    search.dispatchEvent(new view.window.Event("input",{bubbles:true}));
    expect(reload()).toBe(false);
    expect(view.window.sessionStorage.getItem(key)).toBeNull();
    search.blur();
    const chat=view.document.createElement("section");
    view.document.body.append(chat);
    chat.dataset.chatBusy="true";
    expect(reload()).toBe(false);
    delete chat.dataset.chatBusy;
    const composer=view.document.createElement("textarea");
    chat.append(composer);
    composer.focus();
    expect(reload()).toBe(false);
    composer.blur();
    chat.remove();
    const title=view.document.querySelector<HTMLInputElement>(".meeting-title")!;
    title.focus();
    expect(reload()).toBe(false);
    expect(view.window.sessionStorage.getItem(key)).toBeNull();
    title.blur();
    expect(reload()).toBe(true);
    place=view.window.sessionStorage.getItem(key)!;
    expect(JSON.parse(place)).toMatchObject({page:"meeting",id:"a",tab:"info"});
  } finally {view.dispose();}
  const resumed=mainHarness({},undefined,undefined,{width:900,place});
  try {
    await resumed.settle(10);
    expect(resumed.document.querySelector(".meeting-info")).toBeTruthy();
    expect(resumed.window.sessionStorage.getItem(key)).toBeNull();
  } finally {resumed.dispose();}
});

test("Solid sidebar tabs keep the meeting open, release hidden pages and only watch the visible thread directory",async()=>{
  let loads=0;
  const updates:string[][]=[];
  const view=settingsHarness({
    conversations:async input=>{
      if (input.thread==="") loads++;
      return conversation(input.thread!);
    },
    refreshChat:async input=>{
      updates.push(input.changed);
      expect(input.includePage).toBe(false);
      return {threads:input.changed.map(id=>({id,title:"updated "+id,archived:false})),atCapacity:false};
    },
  });
  const {window,document,click,changes,settle,reads,released}=view;
  const selected=()=>document.querySelector(".sidebar-tabs [aria-selected=true]")?.id;
  const change=(id:string)=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"conversation",target:{scope:"personal",id}}}));
  try {
    await settle(10);
    await click(".meeting-row .row");
    const title=document.querySelector(".meeting-title");
    expect(title).toBeTruthy();
    await click(".meeting-section h3 button");
    expect(document.querySelector(".meeting-row")).toBeNull();
    const tab=document.querySelector("#sidebar-meetings")!;
    tab.dispatchEvent(new window.KeyboardEvent("keydown",{key:"ArrowRight",bubbles:true}));
    await settle();
    expect(selected()).toBe("sidebar-projects");
    expect(document.activeElement?.id).toBe("sidebar-projects");
    expect(document.querySelector(".meeting-title")===title).toBe(true);
    expect(released).toEqual([reads[0]!.token]);
    expect(document.querySelector("aside .new-project")).toBeTruthy();
    expect(loads).toBe(0);
    await click("#sidebar-chat");
    expect(loads).toBe(1);
    expect(document.querySelector("aside .thread-option")?.textContent).toContain("thread a");
    change("other");await settle();
    expect(loads).toBe(1);
    const update=()=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"conversation",target:{scope:"personal",id:""},thread:"b"}}));
    update();update();await settle();
    expect(updates).toEqual([["b"]]);
    expect(loads).toBe(1);
    expect(document.querySelector("aside .thread-directory")?.textContent).toContain("updated b");
    expect(document.querySelector("aside .thread-directory")?.textContent).toContain("thread a");
    change("");change("");await settle();
    expect(loads).toBe(2);
    await click("aside .thread-option button");
    expect(document.querySelector("aside .thread-option [aria-current=true]")?.textContent).toContain("thread a");
    expect(document.querySelector(".main-chat")?.textContent).toContain("question a");
    await click("aside .thread-option + .thread-option button");
    expect(document.querySelector("aside .thread-option [aria-current=true]")?.textContent).toContain("thread b");
    expect(loads).toBe(2);
    await click("#sidebar-meetings");
    expect(reads).toHaveLength(2);
    expect(document.querySelector(".meeting-section h3 button")?.getAttribute("aria-expanded")).toBe("false");
    await click(".meeting-section h3 button");
    expect(document.querySelectorAll(".meeting-row")).toHaveLength(2);
  } finally {view.dispose();}
});

test("Solid sidebar updates draft text locally and only applies storage events from the selected workspace",async()=>{
  let reads=0;
  const view=botHarness({
    chatDraftMarkers:async()=>{reads++;return [];},
    conversations:async()=>({...conversation(""),messages:[]}),
  });
  const {document,window,localStorage,click,type,settle}=view;
  const text=()=>document.querySelector("aside .thread-directory")?.textContent;
  const change=async(key:string,prompt:string)=>{
    if (prompt) localStorage.setItem(key,JSON.stringify({prompt,fresh:false}));
    else localStorage.removeItem(key);
    window.dispatchEvent(Object.assign(new window.Event("storage"),{key}));await settle();
  };
  try {
    await settle(10);await click("#sidebar-chat");
    const key="chat:personal:workspace:draft:"+crypto.randomUUID()+":draft";
    await change(key.replace("workspace","other"),"other space");
    expect(text()).not.toContain("other space");
    await change(key,"second draft");
    expect(text()).toContain("second draft");
    await click("aside .thread-create");
    const initial=reads;
    await type(".main-chat textarea","local edit");
    expect(text()).toContain("local edit");
    expect(text()).toContain("second draft");
    await change(key,"");
    expect(text()).not.toContain("second draft");
    expect(text()).toContain("local edit");
    await type(".main-chat textarea","");
    expect(text()).not.toContain("local edit");
    expect(reads).toBe(initial);
    await click('.window-navigation [aria-label="ダッシュボード"]');
    await change("chat:personal:workspace::draft","legacy draft");
    expect(document.querySelector("aside [data-draft]")?.getAttribute("aria-current")).toBe("false");
    await click("aside [data-draft]");
    expect(document.querySelector<HTMLTextAreaElement>(".main-chat textarea")?.value).toBe("legacy draft");
  } finally {view.dispose();}
});

test("command search shows the first nine meeting shortcuts and opens the numbered result",async()=>{
  const items=Array.from({length:10},(_,i)=>entry("hit-"+i));
  const view=mainHarness({readLibraryPage:async()=>({version:1,snapshot:{items,more:false}})});
  const {document,window,settle}=view;
  try {
    await settle(10);
    expect(document.querySelector(".meeting-row kbd")).toBeNull();
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"f",metaKey:true}));await settle(10);
    const hints=Array.from(document.querySelectorAll("#search-results .meeting-row kbd"));
    expect(hints.map(k=>k.textContent)).toEqual(items.slice(0,9).map((_,i)=>"⌘"+(i+1)));
    expect(hints[8]?.closest("button")?.getAttribute("aria-keyshortcuts")).toBe("Meta+9");
    document.querySelector("#search")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"9",metaKey:true,bubbles:true,cancelable:true}));
    await settle(10);
    expect(document.querySelector<HTMLInputElement>(".meeting-title")?.value).toBe("hit-8");
  } finally {view.dispose();}
});

test("Solid command search preserves a hidden sidebar and resumes the previous inline query without losing its subscription",async()=>{
  const view=botHarness({});
  const {document,window,click,type,reads,released,settle}=view;
  const open=async()=>{
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"f",metaKey:true}));await settle(10);
    expect(document.querySelector(".search-dialog[open]")).toBeTruthy();
    expect(document.querySelectorAll("#search")).toHaveLength(1);
    expect(document.activeElement?.id).toBe("search");
  };
  try {
    await settle(10);await type("#search","inline");await settle(200);
    const previous=reads.at(-1)!;
    await open();
    expect(released).toContain(previous.token);
    expect(reads.at(-1)?.slot).toBe("search");
    await type("#search","modal");await settle(200);
    document.querySelector("#search")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Escape",bubbles:true,cancelable:true}));
    await settle(200);
    expect(document.querySelector(".search-dialog")).toBeNull();
    expect(document.querySelector<HTMLInputElement>("#search")?.value).toBe("inline");
    expect(reads.at(-1)?.filter.query).toBe("inline");
    await click('.window-navigation [aria-label="サイドバーを閉じる"]');
    await open();await settle(200);
    expect(document.querySelector("aside")).toBeNull();
    expect(document.querySelector<HTMLInputElement>("#search")?.value).toBe("modal");
    await click("#search-results .meeting-row .row");
    expect(document.querySelector("aside,.search-dialog")).toBeNull();
    expect(document.querySelector<HTMLInputElement>(".meeting-title")?.value).toBe("a");
    expect(released).toContain(reads.at(-1)!.token);
  } finally {view.dispose();}
});

test("Solid searches across tabs, opens participant hits in meeting info and returns to projects on clear",async()=>{
  const view=botHarness({
    readLibraryPage:async()=>({version:1,snapshot:{items:[{...entry("a"),matched:"participants",matchText:"guest",excerpt:"guest"}],more:false}}),
    meeting:async({id})=>({...detail(id),metadata:{favorite:false,trashed:false,participants:"guest",projectId:null}}),
  });
  const {document,click,type,settle}=view;
  try {
    await settle(10);await click("#sidebar-projects");
    await type("#search","guest");await settle(200);
    expect(document.querySelector(".meeting-section h3")).toBeNull();
    await click(".meeting-row .row");
    expect(document.querySelector(".meeting-info")?.textContent).toContain("guest");
    await type("#search","");
    expect(document.querySelector("aside .new-project")).toBeTruthy();
    expect(document.querySelector(".meeting-info")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid main preserves unchanged rows across reordered deltas, rejects stale details and travels through history",async()=>{
  const delayed=Promise.withResolvers<ReturnType<typeof detail>>();
  let first=true;
  const view=mainHarness({
    readLibraryPage:async({version})=>version ?
      {base:1,version:2,meetings:{items:[{...entry("b"),title:"changed"}],order:["b","a"],more:false}} :
      {version:1,snapshot:{items:[entry("a"),entry("b")],more:false}},
    meeting:async({id})=>{if (first) {first=false;return delayed.promise;}return detail(id);},
  });
  const {document,reads,changes,settle}=view;
  const rows=()=>document.querySelectorAll<HTMLButtonElement>(".meeting-row button.row");
  const title=()=>document.querySelector<HTMLInputElement>(".meeting-preview .meeting-title")?.value;
  try {
    await settle(10);
    const a=rows()[0]!;
    a.click();await settle();
    rows()[1]!.click();await settle();
    delayed.resolve(detail("a"));await settle();
    expect(title()).toBe("b");
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.focus();
    changes.dispatchEvent(new Event("library:"+reads[0]!.token));
    await settle();
    expect(rows()[1]===a).toBe(true);
    expect(rows()[0]!.textContent).toContain("changed");
    expect(document.activeElement===input).toBe(true);
    for (const [key,expected] of [["[","a"],["]","b"]]) {
      view.window.dispatchEvent(new view.window.KeyboardEvent("keydown",{metaKey:true,key}));
      await settle();
      expect(title()).toBe(expected);
    }
  } finally {view.dispose();}
});

test("Solid library repairs emptied last pages together without moving a surviving page",async()=>{
  let removed=false;
  const view=mainHarness({
    readLibraryPage:async({filter,version})=>{
      if (!filter.query) return {version:1,snapshot:{items:[],more:false}};
      if (version) return {version:2,base:1,meetings:{items:[],order:[],more:false},images:{items:[],order:[],more:false}};
      const shot=filter.imageOffset ? "tail" : "first";
      const id=filter.projectOffset ? "project 41" : "project 1";
      return {version:1,snapshot:{
        items:[entry(filter.offset ? "meeting 101" : "meeting 1")],more:!removed && !filter.offset,
        images:{items:[{...entry("meeting"),shot,captured:1,offsetMs:null,source:"ocr",matchText:"hit",excerpt:"hit "+shot}],more:!removed && !filter.imageOffset},
        projects:{items:[{id,name:id,matchText:"project"}],more:!filter.projectOffset},
      }};
    },
  });
  const {document,window,settle,changes,reads,released}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(10);};
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="hit";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    for (const scope of ["meetings","images","projects"]) {
      await click(`[data-scope="${scope}"]`);await click(".paging button:last-child");
    }
    const active=document.querySelector<HTMLButtonElement>("nav button.row")!;
    active.focus();
    const prior=reads.at(-1)!;
    expect(prior.filter).toMatchObject({offset:100,imageOffset:40,projectOffset:40});
    removed=true;
    const start=reads.length;
    changes.dispatchEvent(new Event("library:"+prior.token));await settle(20);
    expect(reads.slice(start).map(r=>r.version)).toEqual([1,0]);
    expect(reads.at(-1)?.filter).toMatchObject({offset:0,imageOffset:0,projectOffset:40});
    expect(released).toContain(prior.token);
    expect(document.activeElement===active && active.isConnected).toBe(true);
    expect(active.textContent).toBe("project 41");
    await click('[data-scope="images"]');
    expect(document.querySelector(".image-excerpt")?.textContent).toBe("hit first");
    await click('[data-scope="meetings"]');
    expect(document.querySelector(".meeting-label .truncate")?.textContent).toBe("meeting 1");
    expect(!!document.querySelector(".paging")).toBe(false);
    await click('[data-scope="projects"]');await click(".paging button:first-child");await settle(210);
    expect(reads.at(-1)?.filter).toMatchObject({offset:0,imageOffset:0,projectOffset:0});
  } finally {view.dispose();}
});

test("Solid library retries the repaired page once without offering the removed row",async()=>{
  const retry=Promise.withResolvers<void>();
  let removed=false,failed=false;
  const view=mainHarness({readLibraryPage:async({filter,version})=>{
    if (!filter.query) return {version:1,snapshot:{items:[],more:false}};
    if (version) {
      removed=true;
      return {base:version,version:version+1,meetings:{items:[],order:[],more:false}};
    }
    if (removed && !failed) {failed=true;throw Error("read failed");}
    if (removed) await retry.promise;
    return {version:1,snapshot:{items:[entry(filter.offset ? "last" : "first")],more:!removed && !filter.offset}};
  }});
  const {document,window,settle,changes,reads}=view;
  const row=()=>document.querySelector<HTMLButtonElement>(".meeting-row .row");
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="hit";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    document.querySelector<HTMLButtonElement>(".paging button:last-child")!.click();await settle(10);
    row()!.focus();
    changes.dispatchEvent(new Event("library:"+reads.at(-1)!.token));await settle(20);
    const repair=reads.at(-1)!;
    expect(repair.filter.offset).toBe(0);
    expect(!!row()).toBe(false);
    expect(document.body.textContent).not.toContain("条件に合う会議がありません");
    const button=document.querySelector<HTMLButtonElement>("aside [role=alert] button")!;
    expect(document.activeElement===button).toBe(true);
    const start=reads.length;
    button.click();button.click();await settle(10);
    expect(button.getAttribute("aria-disabled")).toBe("true");
    retry.resolve();await settle(20);
    expect(reads.slice(start)).toEqual([repair]);
    expect(input.value).toBe("hit");
    expect(row()?.textContent).toContain("first");
    expect(document.activeElement===row()).toBe(true);
    expect(button.isConnected).toBe(false);
  } finally {retry.resolve();view.dispose();}
});

test("Solid library keeps the focused row on refresh failure and ignores a late retry after editing",async()=>{
  const retry=Promise.withResolvers<void>();
  let failed=false;
  const view=mainHarness({readLibraryPage:async({filter,version})=>{
    if (version) {failed=true;throw Error("read failed");}
    if (failed && !filter.query) await retry.promise;
    return {version:1,snapshot:{items:[entry(filter.query || "old")],more:false}};
  }});
  const {document,window,settle,changes,reads,released}=view;
  try {
    await settle(10);
    const token=reads.at(-1)!.token;
    const row=document.querySelector<HTMLButtonElement>(".meeting-row .row")!;
    row.focus();changes.dispatchEvent(new Event("library:"+token));await settle(10);
    expect(document.activeElement===row).toBe(true);
    row.dispatchEvent(new window.KeyboardEvent("keydown",{key:"ArrowDown",bubbles:true}));
    const button=document.querySelector<HTMLButtonElement>("aside [role=alert] button")!;
    expect(document.activeElement===button).toBe(true);
    button.click();await settle(10);
    expect(row.isConnected).toBe(true);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.focus();input.value="new";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    expect(released).toContain(token);
    retry.resolve();await settle(10);
    expect(document.querySelector(".meeting-label .truncate")?.textContent).toBe("new");
    expect(document.activeElement===input).toBe(true);
    expect(button.isConnected).toBe(false);
  } finally {retry.resolve();view.dispose();}
});

test("Solid directory returns to the first page after the last meeting leaves and ignores a retired reader",async()=>{
  let removed=false;
  const view=mainHarness({readLibraryPage:async({filter,version})=>{
    if (version) return {base:1,version:2,meetings:{items:[],order:[],more:false}};
    return {version:1,snapshot:{items:[entry(filter.offset ? "last" : "first")],more:!filter.offset && !removed}};
  }});
  const {document,window,settle,changes,reads}=view;
  const row=()=>document.querySelector<HTMLButtonElement>(".meeting-row .row")!;
  try {
    await settle(10);
    document.querySelector<HTMLButtonElement>(".paging button:last-child")!.click();await settle(10);
    const token=reads.at(-1)!.token;
    expect(row().textContent).toContain("last");
    row().focus();
    row().dispatchEvent(new window.KeyboardEvent("keydown",{key:"a",metaKey:true,bubbles:true}));await settle();
    expect(document.querySelector(".meeting-selection")).toBeTruthy();
    removed=true;
    changes.dispatchEvent(new Event("library:"+token));await settle(20);
    expect(row()?.textContent).toContain("first");
    expect(document.activeElement===row()).toBe(true);
    expect(!!document.querySelector(".meeting-selection")).toBe(false);
    changes.dispatchEvent(new Event("library:"+token));await settle();
    expect(reads.map(r=>r.filter.offset ?? 0)).toEqual([0,100,100,0]);
  } finally {view.dispose();}
});

test("Solid command search reopens at the recovered page even if the old page exists again",async()=>{
  const view=mainHarness({readLibraryPage:async({filter,version})=>version ?
    {base:version,version:version+1,meetings:{items:[],order:[],more:false}} :
    {version:1,snapshot:{items:[entry(filter.offset ? "last" : "first")],more:!filter.offset}}});
  const {document,window,settle,changes,reads}=view;
  const open=()=>window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"f",metaKey:true}));
  try {
    await settle(10);open();await settle(10);
    const input=document.querySelector<HTMLInputElement>(".search-dialog #search")!;
    input.value="visit";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    document.querySelector<HTMLButtonElement>(".search-dialog .paging button:last-child")!.click();await settle(10);
    const last=reads.at(-1)!;
    expect(last.filter.offset).toBe(100);
    changes.dispatchEvent(new Event("library:"+last.token));await settle(20);
    expect(reads.at(-1)?.filter.offset).toBe(0);
    input.focus();input.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Escape",bubbles:true,cancelable:true}));await settle();
    open();await settle(210);
    expect(reads.at(-1)?.filter).toMatchObject({query:"visit",offset:0});
    expect(document.querySelector("#search-results .meeting-label")?.textContent).toContain("first");
  } finally {view.dispose();}
});

test("Solid search drops a delayed first page when the query changes during recovery",async()=>{
  const delayed=Promise.withResolvers<LibraryUpdate>();
  let repairing=false;
  const view=mainHarness({readLibraryPage:async({filter,version})=>{
    if (filter.query==="old") {
      if (version) {
        repairing=true;
        return {version:2,base:1,meetings:{items:[],order:[],more:false}};
      }
      if (repairing) return delayed.promise;
    }
    return {version:1,snapshot:{items:[entry(filter.query || "recent")],more:!filter.offset}};
  }});
  const {document,window,settle,changes,reads,released}=view;
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    const search=async(query:string)=>{
      input.focus();input.value=query;input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    };
    await search("old");
    document.querySelector<HTMLButtonElement>(".paging button:last-child")!.click();await settle(10);
    changes.dispatchEvent(new Event("library:"+reads.at(-1)!.token));await settle();
    const replacement=reads.at(-1)!;
    expect(replacement.filter).toMatchObject({query:"old",offset:0});
    await search("new");
    expect(released).toContain(replacement.token);
    delayed.resolve({version:1,snapshot:{items:[entry("obsolete")],more:false}});await settle();
    expect(document.querySelector(".meeting-label .truncate")?.textContent).toBe("new");
    expect(document.activeElement===input).toBe(true);
  } finally {view.dispose();}
});

test("Solid main pages images by shot, drops stale preview requests and closes its search subscription",async()=>{
  const delayed=Promise.withResolvers<string>();
  const shots=["one","two","three"].map(id=>({id,created:1,version:2,crop:null,recording:null,offsetMs:null,recognized:true}));
  const view=mainHarness({
    readLibraryPage:async({filter})=>{
      const snapshot={items:[],more:false};
      if (!filter.query) return {version:1,snapshot};
      const items=(filter.imageOffset ? shots.slice(2) : shots.slice(0,2)).map(shot=>({
        ...entry("meeting"),shot:shot.id,captured:1,offsetMs:null,source:"ocr" as const,matchText:"資料",excerpt:"資料 "+shot.id,
      }));
      return {version:1,snapshot:{...snapshot,images:{items,more:!filter.imageOffset},projects:{items:[],more:false}}};
    },
    meeting:async()=>({...detail("meeting"),shots}),
    image:async({shot})=>shot==="one" ? delayed.promise : "data:image/png,"+shot,
  });
  const {document,reads,released,settle,window}=view;
  const rows=()=>document.querySelectorAll<HTMLButtonElement>(".image-results button");
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="資料";
    input.dispatchEvent(new window.Event("input",{bubbles:true}));
    await settle(220);
    expect(reads.at(-1)?.slot).toBe("search");
    expect(rows()).toHaveLength(2);
    for (const index of [0,1]) {rows()[index]!.click();await settle();}
    delayed.resolve("data:image/png,one");
    await settle();
    expect(document.querySelector(".meeting-preview img")?.getAttribute("src")).toBe("data:image/png,two");
    document.querySelector<HTMLButtonElement>(".paging button:last-child")!.click();
    await settle(10);
    expect(reads.at(-1)?.filter.imageOffset).toBeGreaterThan(0);
    expect(rows()).toHaveLength(1);
    expect(rows()[0]!.textContent).toContain("資料 three");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"b",metaKey:true}));
    await settle();
    expect(released).toEqual(reads.map(row=>row.token));
    expect(document.querySelector("aside")).toBeNull();
  } finally {view.dispose();}
});

test("Solid main keeps a replaced archive when a copy finishes and defers reload until the review closes",async()=>{
  const saved=Promise.withResolvers<{status:"saved";id:string}>();
  const view=mainHarness({restoreNoteCopy:async()=>saved.promise});
  const {document,localStorage,settle,changes}=view;
  const key="pending-edit:workspace:backup:100";
  const reload=()=>changes.dispatchEvent(new Event("canReload",{cancelable:true}));
  async function click(selector:string) {
    document.querySelector<HTMLButtonElement>(selector)!.click();
    await settle();
  }
  try {
    localStorage.setItem(key,JSON.stringify(detail("archive").meeting));
    await settle(10);
    expect(reload()).toBe(true);
    await click(".archive-toggle");
    await click(".archived-edits .row");
    expect(reload()).toBe(false);
    await click("dialog.recovery-sheet .primary");
    localStorage.setItem(key,"replacement");
    saved.resolve({status:"saved",id:"copy"});
    await settle();
    expect(localStorage.getItem(key)).toBe("replacement");
    expect(document.querySelector("dialog [role=alert]")?.textContent).toContain("削除できませんでした");
    await click('dialog.recovery-sheet [aria-label="閉じる"]');
    expect(reload()).toBe(true);
  } finally {view.dispose();}
});

test("Solid selection follows IDs through page replacement, ignores IME and clears on paging",async()=>{
  const view=mainHarness({
    readLibraryPage:async({version,filter})=>version ? {
      base:1,version:2,meetings:{items:[entry("d")],order:["d","b","c"],more:true},
    } : {version:1,snapshot:{items:(filter.offset ? ["e"] : ["a","b","c"]).map(entry),more:!filter.offset}},
  });
  const {document,window,changes,reads,settle}=view;
  const rows=()=>document.querySelectorAll<HTMLButtonElement>(".meeting-row .row");
  const key=(key:string,isComposing=false)=>rows()[0]!.dispatchEvent(new window.KeyboardEvent("keydown",{key,metaKey:true,bubbles:true,isComposing}));
  try {
    await settle(10);
    key("a",true);await settle();
    expect(document.querySelector(".meeting-selection")).toBeNull();
    for (const index of [0,1]) {
      rows()[index]!.dispatchEvent(new window.MouseEvent("click",{bubbles:true,metaKey:index===0,shiftKey:index===1}));
      await settle();
    }
    const selected=()=>Array.from(rows()).filter(row=>row.getAttribute("aria-pressed")==="true").map(row=>row.querySelector(".truncate")?.textContent);
    expect(selected()).toEqual(["a","b"]);
    changes.dispatchEvent(new Event("library:"+reads[0]!.token));
    await settle();
    expect(selected()).toEqual(["b"]);
    expect(document.querySelector<HTMLInputElement>(".meeting-selection input")?.indeterminate).toBe(true);
    key("Escape");await settle();
    expect(document.querySelector(".meeting-selection")).toBeNull();
    expect(document.activeElement?.id).toBe("search");
    key("a");await settle();
    expect(selected()).toEqual(["d","b","c"]);
    document.querySelector<HTMLButtonElement>(".paging button:last-child")!.click();
    await settle(10);
    expect(rows()[0]?.textContent).toContain("e");
    expect(document.querySelector(".meeting-selection")).toBeNull();
  } finally {view.dispose();}
});

test("Solid selection forgets a returning meeting for bulk actions and Shift ranges",async()=>{
  const requests:string[][]=[];
  const view=mainHarness({
    readLibraryPage:async({version})=>{
      if (!version) return {version:1,snapshot:{items:["a","b","c","d"].map(entry),more:false}};
      const order=version===1 ? ["a","c","d"] : ["a","b","c","d"];
      return {base:version,version:version+1,meetings:{items:version===1 ? [] : [entry("b")],order,more:false}};
    },
    reviewMeetings:async({ids})=>{
      requests.push(ids);
      return ids.map(id=>({...entry(id),favorite:false,trashed:false,projectId:null}));
    },
  });
  const {document,window,changes,reads,settle}=view;
  const rows=()=>document.querySelectorAll<HTMLButtonElement>(".meeting-row .row");
  const selected=()=>Array.from(rows()).filter(row=>row.getAttribute("aria-pressed")==="true").map(row=>row.querySelector(".truncate")?.textContent);
  try {
    await settle(10);
    const first=rows()[0]!;
    first.dispatchEvent(new window.MouseEvent("click",{bubbles:true,metaKey:true}));await settle();
    rows()[1]!.click();first.focus();await settle();
    expect(selected()).toEqual(["a","b"]);
    const update=()=>changes.dispatchEvent(new Event("library:"+reads[0]!.token));
    update();await settle();
    expect(selected()).toEqual(["a"]);
    update();await settle();
    expect(document.activeElement===first).toBe(true);
    document.querySelector<HTMLButtonElement>(".meeting-selection .to-trash")!.click();await settle();
    expect(requests).toEqual([["a"]]);
    document.querySelector<HTMLButtonElement>(".review-buttons button")!.click();await settle();
    rows()[3]!.dispatchEvent(new window.MouseEvent("click",{bubbles:true,shiftKey:true}));await settle();
    expect(selected()).toEqual(["a","d"]);
  } finally {view.dispose();}
});

test("Solid selection exits when the first page empties and does not resume on restore",async()=>{
  const view=mainHarness({readLibraryPage:async({version})=>({
    version:version+1,snapshot:{items:version===1 ? [] : [entry("only")],more:false},
  })});
  const {document,window,changes,reads,settle}=view;
  const row=()=>document.querySelector<HTMLButtonElement>(".meeting-row .row");
  try {
    await settle(10);
    row()!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"a",metaKey:true,bubbles:true}));await settle();
    expect(row()?.getAttribute("aria-pressed")).toBe("true");
    const update=()=>changes.dispatchEvent(new Event("library:"+reads[0]!.token));
    update();await settle();
    expect(!!row()).toBe(false);
    expect(!!document.querySelector(".meeting-selection")).toBe(false);
    update();await settle();
    expect(row()?.hasAttribute("aria-pressed")).toBe(false);
  } finally {view.dispose();}
});

test("Solid settings search, preview and save serially, preserving newer changes and independent model settings",async()=>{
  const first=Promise.withResolvers<void>();
  const writes:Parameters<MainAPI["configure"]>[0][]=[];
  let preferences:typeof defaultPreferences={...defaultPreferences,appLanguage:"ja",summaryProvider:"fixture",summaryModel:"keep"};
  const view=mainHarness({
    settings:async()=>({preferences,version:"test"}),
    configure:async input=>{writes.push(input);if (writes.length===1) await first.promise;preferences=input.preferences;},
  });
  const {document,window,settle,changes}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(5);};
  try {
    await settle(10);await click('.window-navigation [aria-label="設定"]');
    const search=document.querySelector<HTMLInputElement>(".settings-search input")!;
    search.value="ｄａｒｋ";search.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    expect(document.querySelector("section[data-category]")?.getAttribute("data-category")).toBe("appearance");
    await click('input[name=theme][value=dark]');
    expect(document.documentElement.dataset.theme).toBe("dark");
    expect(writes).toHaveLength(1);
    await click('input[name=darkColorTheme][value=rose]');
    expect(writes).toHaveLength(1);
    await click(".settings-dialog > .session button");
    expect(document.querySelector(".settings-dialog[open]")).not.toBeNull();
    first.resolve();await settle(15);
    expect(writes).toHaveLength(2);
    expect(writes[1]?.baseline?.theme).toBe("dark");
    expect(preferences).toMatchObject({theme:"dark",darkColorTheme:"rose",lightColorTheme:"dahlia",summaryModel:"keep"});
    expect(document.querySelector(".settings-dialog")).toBeNull();
    let opened=false;
    changes.dispatchEvent(new CustomEvent("revealSetting",{cancelable:true,detail:{destination:{page:"general",focus:"appearance.language"},
      resolve:(value:boolean)=>{opened=value;}}}));
    await settle();
    expect(opened).toBe(true);
    const language=document.querySelector<HTMLSelectElement>("[name=appLanguage]")!;
    expect(document.activeElement===language).toBe(true);
    language.value="en";language.dispatchEvent(new window.Event("change",{bubbles:true}));await settle(10);
    expect(document.querySelector(".settings-dialog h2")?.textContent).toContain("General");
    expect(preferences.appLanguage).toBe("en");
  } finally {first.resolve();view.dispose();}
});

test("a rejected language change reports the save error in the restored language",async()=>{
  for (const [saved,requested,message,expected] of [
    ["ja","en","画像解析は Mac 上の文字認識のみ利用できます。","画像解析は Mac 上の文字認識のみ利用できます。"],
    ["en","ja","設定が変更されました。設定を開き直してください。","Settings changed. Reopen settings and try again."],
  ] as const) {
    const failed=Promise.withResolvers<void>();
    const view=mainHarness({
      settings:async()=>({preferences:{...defaultPreferences,appLanguage:saved},version:"test"}),
      configure:()=>failed.promise,
    });
    const {document,window,settle}=view;
    try {
      await settle(10);
      document.querySelector<HTMLButtonElement>('.window-navigation [aria-label="設定"]')!.click();
      await settle(10);
      const select=document.querySelector<HTMLSelectElement>("[name=appLanguage]")!;
      expect(select.value).toBe(saved);
      select.value=requested;
      select.dispatchEvent(new window.Event("change",{bubbles:true}));
      await settle(10);
      expect(document.documentElement.lang).toBe(requested);
      failed.reject(Error(message));
      await settle(10);
      expect(document.documentElement.lang).toBe(saved);
      expect(select.value).toBe(saved);
      expect(document.querySelector(".settings-actions [role=alert]")?.textContent).toBe(expected);
    } finally {failed.resolve();view.dispose();}
  }
});

test("Solid settings roll back rejected changes and resolve conflicting edits without overwriting another window",async()=>{
  let preferences=defaultPreferences,writes=0;
  const view=mainHarness({
    settings:async()=>({preferences,version:"test"}),
    configure:async()=>{writes++;throw Error("disk full");},
  });
  const {document,window,settle,changes}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(8);};
  try {
    await settle(10);await click('.window-navigation [aria-label="設定"]');
    await click(".settings-pages nav button[data-page=appearance]");
    await click('input[name=theme][value=dark]');
    expect(document.querySelector(".settings-actions [role=alert]")?.textContent).toContain("disk full");
    expect(document.documentElement.dataset.theme).toBe(defaultPreferences.theme);
    const size=document.querySelector<HTMLInputElement>(".appearance input[type=range]")!;
    size.value="16";size.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    preferences={...preferences,textSize:17};
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences"}}));await settle();
    expect(size.value).toBe("16");
    await click(".settings-dialog > .session button");
    expect(document.querySelector(".setting-conflict")?.textContent).toContain("変更を破棄");
    await click(".setting-conflict button:first-of-type");
    await click(".setting-conflict button:first-of-type");
    expect(size.value).toBe("17");
    expect(writes).toBe(1);
  } finally {view.dispose();}
});

test("Solid settings recover a failed load and restore the saved audio retention when shortening is cancelled",async()=>{
  let loads=0;
  const writes:unknown[]=[];
  const view=mainHarness({
    settings:async()=>{if (!loads++) throw Error("unavailable");return {preferences:defaultPreferences,version:"test"};},
    configure:async input=>{writes.push([input.baseline?.retentionDays,input.preferences.retentionDays]);throw Error("cancelled");},
  });
  const {document,window,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(5);};
  try {
    await settle(10);await click('.window-navigation [aria-label="設定"]');
    expect(document.querySelector(".settings-dialog [role=alert]")?.textContent).toContain("unavailable");
    await click(".settings-dialog [role=alert] button");
    const field=document.querySelector<HTMLSelectElement>('[data-setting="general.audioRetention"] select')!;
    expect(field.value).toBe(String(defaultPreferences.retentionDays));
    field.value="1";field.dispatchEvent(new window.Event("change",{bubbles:true}));await settle(10);
    expect(writes).toEqual([[defaultPreferences.retentionDays,1]]);
    expect(field.value).toBe(String(defaultPreferences.retentionDays));
    expect(document.querySelector(".settings-dialog [role=alert]")?.textContent).toContain("cancelled");
    await click(".settings-dialog > .session button");
    expect(document.querySelector(".settings-dialog")).toBeNull();
  } finally {view.dispose();}
});

test("AI setup from a search batch preserves the search dialog and selection",async()=>{
  const view=mainHarness({});
  const {document,window,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"f",metaKey:true}));await settle(10);
    document.querySelector(".search-dialog .meeting-row .row")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"a",metaKey:true,bubbles:true}));
    await settle();
    const batch='.search-dialog[open] .meeting-selection [aria-label="一括要約"]';
    await click(batch);await click(".meeting-review .commit");
    expect(document.querySelector('.settings-dialog[open] [data-category="providers"]')).toBeTruthy();
    await click(".settings-dialog > .session button");
    await click(batch);
    expect(document.querySelectorAll(".review-rows li")).toHaveLength(2);
  } finally {view.dispose();}
});

test("Solid batch summaries require reviewed settings, keep a previous batch visible and scope actions to their runs",async()=>{
  const overview=projectOverview([]);
  const state:Awaited<ReturnType<MainAPI["activity"]>>={summaries:[],titles:{a:"商談",b:"会議"}};
  const writes:unknown[]=[];
  const view=mainHarness({
    overview:async()=>structuredClone(overview),activity:async()=>structuredClone(state),
    summarizeMany:async request=>{writes.push(request);},stopBatch:async request=>{writes.push(request);},
    dismissBatch:async request=>{writes.push(request);},interrupt:async request=>{writes.push(request);},
    dismissSummaryTask:async request=>{writes.push(request);},
  });
  const {document,window,changes,settle,reads}=view;
  const button=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!;
  const change=async(kind="summaries")=>{changes.dispatchEvent(new CustomEvent("changed",{detail:{kind}}));await settle();};
  const review=async()=>{
    button(".meeting-row .row").dispatchEvent(new window.KeyboardEvent("keydown",{key:"a",metaKey:true,bubbles:true}));
    await settle();
    button('.meeting-selection [aria-label="一括要約"]').click();await settle();
    return button(".review-buttons .commit");
  };
  try {
    await settle(10);
    const setup=await review();
    expect(setup.textContent).toBe("AI を設定");
    setup.click();await settle();
    expect(document.querySelector('.settings-dialog[open] [data-category="providers"]')).toBeTruthy();
    expect(writes).toBeEmpty();
    button(".settings-dialog > .session button").click();await settle();
    button('.meeting-selection [aria-label="一括要約"]').click();await settle();
    const apply=button(".review-buttons .commit");
    expect(document.querySelector(".meeting-review")?.textContent).toContain("設定で要約モデル");
    Object.assign(overview.generation,{summaryConfigured:true,summaryImages:true});
    await change("preferences");
    expect(document.querySelector(".review-images")?.textContent).toContain("最大8枚");
    const style=document.querySelector<HTMLSelectElement>(".review-fields select")!;
    style.value="brief";style.dispatchEvent(new window.Event("change",{bubbles:true}));await settle();
    apply.click();apply.click();await settle();
    expect(writes).toEqual([{ids:["a","b"],detail:"brief",summaryImages:true}]);
    const before=reads.length;
    state.batch={runId:"batch",status:"running",saved:0,total:2,failures:[{id:"b",message:"failed"}]};
    state.summaries=[{id:"a",runId:"inside",batch:true,stage:"images"},{id:"b",runId:"single",batch:false,stage:"writing"}];
    await change();
    expect(document.querySelector(".summary-batch")?.textContent).toContain("画像を解析中");
    expect(document.querySelectorAll(".summary-task")).toHaveLength(1);
    button(".summary-batch-action").click();button(".summary-task-action").click();
    state.batch.status="stopping";await change();
    expect(button(".summary-batch-action").disabled).toBe(true);
    state.batch.status="stopped";state.summaries=[{id:"b",runId:"single",batch:false,stage:"stopped"}];await change();
    expect((await review()).disabled).toBe(true);
    expect(document.querySelector(".meeting-review")?.textContent).toContain("前の一括要約");
    button(".review-buttons button").click();await settle();
    button(".summary-batch-action").click();button(".summary-task-action").click();
    expect(writes.slice(1)).toEqual([{runId:"batch"},{id:"b",runId:"single"},{runId:"batch"},{id:"b",runId:"single"}]);
    state.batch=undefined;state.summaries=[];await change();
    expect(document.querySelector(".summary-activity-trigger")).toBeNull();
    expect(reads.length).toBe(before);
  } finally {view.dispose();}
});

test("Solid meeting review freezes the selection, blocks trash during recording and retains a conflict for rechecking",async()=>{
  let running=true;
  const expected=["a","b"].map(id=>({...entry(id),favorite:false,trashed:false,projectId:null}));
  const writes:Parameters<MainAPI["organizeMeetings"]>[0][]=[];
  const pending=Promise.withResolvers<void>();
  const view=mainHarness({
    activity:async()=>({summaries:[],titles:{},job:running ? {meeting:"b",recording:"recording",phase:"transcribing"} : undefined}),
    reviewMeetings:async()=>expected,
    organizeMeetings:async request=>{writes.push(request);await pending.promise;},
  });
  const {document,window,changes,settle}=view;
  const button=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!;
  try {
    await settle(10);
    button(".meeting-row .row").dispatchEvent(new window.KeyboardEvent("keydown",{key:"a",metaKey:true,bubbles:true}));
    await settle();
    button(".meeting-selection .to-trash").click();await settle();
    const apply=button(".meeting-review .destructive");
    expect(apply.disabled).toBe(true);
    expect(document.querySelector(".meeting-review [role=alert]")?.textContent).toContain("文字起こし");
    running=false;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"recordingStatus",id:"b"}}));
    await settle();
    expect(apply.disabled).toBe(false);
    apply.click();apply.click();await settle();
    expect(writes).toEqual([{expected,action:{kind:"trash"}}]);
    expect(button(".review-buttons button").disabled).toBe(true);
    pending.reject(Error("選択した会議が変更されました。内容を確認し直してください。"));
    await settle();
    expect(document.querySelector(".meeting-review [role=alert]")?.textContent).toContain("確認し直して");
    expect(apply.disabled).toBe(true);
    button(".review-buttons button").click();await settle();
    expect(document.querySelector(".meeting-selection")?.textContent).toContain("2 件を選択中");
  } finally {view.dispose();}
});

test("Solid meeting review rejects stale rows and a delayed read cannot replace a newer context selection",async()=>{
  const delayed=Promise.withResolvers<Awaited<ReturnType<MainAPI["reviewMeetings"]>>>();
  const requests:string[][]=[];
  const view=mainHarness({
    reviewMeetings:async({ids})=>{
      requests.push(ids);
      if (requests.length===1) return delayed.promise;
      return [{...entry("b"),trashed:true,projectId:null,favorite:false}];
    },
  });
  const {document,window,settle}=view;
  try {
    await settle(10);
    document.querySelector<HTMLButtonElement>(".meeting-more")!.click();await settle();
    document.querySelector<HTMLButtonElement>(".review-buttons button")!.click();await settle();
    document.querySelectorAll(".meeting-row")[1]!.dispatchEvent(new window.MouseEvent("contextmenu",{bubbles:true,cancelable:true}));
    await settle();
    delayed.resolve([{...entry("a"),trashed:false,projectId:null,favorite:false}]);
    await settle();
    expect(requests).toEqual([["a"],["b"]]);
    expect(document.querySelector(".meeting-review [role=alert]")?.textContent).toContain("確認し直して");
    expect(document.querySelector(".review-rows")).toBeNull();
    expect(document.querySelector<HTMLButtonElement>(".review-buttons .commit")?.disabled).toBe(true);
  } finally {view.dispose();}
});

test("Solid row actions can clear membership and remove an existing favorite without updating another meeting",async()=>{
  const writes:Parameters<MainAPI["organizeMeetings"]>[0][]=[];
  const expected=[{...entry("b"),favorite:true,trashed:false,projectId:"p"}];
  const view=mainHarness({
    reviewMeetings:async()=>expected,
    organizeMeetings:async request=>{writes.push(request);},
  });
  const {document,window,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    const menu=".meeting-row:last-child .meeting-more";
    await click(menu);
    const select=document.querySelector<HTMLSelectElement>(".meeting-review select")!;
    select.value="unassigned";
    select.dispatchEvent(new window.Event("change",{bubbles:true}));
    await settle();
    expect(document.querySelector(".review-membership")?.textContent).toContain("未分類");
    await click(".review-buttons .commit");
    await click(menu);
    await click(".review-modes button:nth-child(2)");
    expect(document.querySelector<HTMLSelectElement>(".meeting-review select")?.value).toBe("remove");
    await click(".review-buttons .commit");
    expect(writes).toEqual([{expected,action:{kind:"clear"}},{expected,action:{kind:"unfavorite"}}]);
  } finally {view.dispose();}
});

test("Solid search resumes after focus leaves an unfinished composition",async()=>{
  const view=mainHarness({});
  const {document,window,settle,reads}=view;
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    const fire=(name:string)=>input.dispatchEvent(new window.Event(name,{bubbles:true}));
    input.focus();
    input.value="訪問";fire("input");await settle(220);
    const loaded=reads.length;
    fire("compositionstart");input.value="訪問き";fire("input");
    input.blur();await settle();
    expect(input.value).toBe("訪問");
    expect(reads).toHaveLength(loaded);
    input.focus();input.value="訪問先";fire("input");await settle(220);
    expect(reads.at(-1)?.filter.query).toBe("訪問先");
  } finally {view.dispose();}
});

test("Solid search waits for IME, resolves exact tags and dates, and ignores an obsolete lookup",async()=>{
  const late=Promise.withResolvers<{items:string[];more:boolean}>();
  const requests:string[][]=[];
  const view=mainHarness({searchTags:async request=>{
    if (!("exact" in request)) throw Error("unexpected tag picker");
    requests.push(request.exact);
    return request.exact[0]==="old" ? late.promise : {items:["Design"],more:false};
  }});
  const {document,window,reads,settle}=view;
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.focus();
    const fire=(name:string)=>input.dispatchEvent(new window.Event(name,{bubbles:true}));
    fire("compositionstart");
    input.value='tag:"old"';
    fire("input");
    input.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    await settle(210);
    expect(reads).toHaveLength(1);
    expect(requests).toHaveLength(0);
    fire("compositionend");await settle();
    expect(requests).toEqual([["old"]]);
    input.value='訪問 tag:"Ｄｅｓｉｇｎ" after:2024-02-29 before:2024-03-02 ';
    fire("input");await settle(220);
    late.resolve({items:["old"],more:false});await settle();
    expect(input.value).toBe("訪問");
    expect(document.querySelectorAll(".filter-tag")).toHaveLength(2);
    expect(reads.at(-1)?.filter).toMatchObject({query:"訪問",tags:["Design"],from:new Date(2024,1,29).getTime(),until:new Date(2024,2,2).getTime()});
    document.querySelector<HTMLButtonElement>(".clear-filters")!.click();await settle(220);
    expect(reads.at(-1)?.filter.tags).toBeUndefined();
    expect(reads.at(-1)?.filter.from).toBeUndefined();
    expect(document.activeElement===input && input.value==="訪問").toBe(true);
  } finally {view.dispose();}
});

test("Solid search cancels queued Enter on blur or edit, opens the final hit and handles numbered shortcuts",async()=>{
  const opened:string[]=[];
  const view=mainHarness({meeting:async({id})=>{opened.push(id);return detail(id);}});
  const {document,window,settle}=view;
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    const type=async(value:string)=>{
      input.value=value;
      input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    };
    const press=async(key:string,metaKey=false)=>{
      input.dispatchEvent(new window.KeyboardEvent("keydown",{key,metaKey,bubbles:true,cancelable:true}));await settle();
    };
    input.focus();
    await type("old");await press("Enter");
    await type("edited");await settle(210);
    expect(opened).toEqual([]);
    await type("blur");await press("Enter");input.blur();await settle(210);
    expect(opened).toEqual([]);
    input.focus();await type("final");await press("Enter");await settle(210);
    expect(opened).toEqual(["a"]);
    await press("2",true);
    expect(opened).toEqual(["a","b"]);
  } finally {view.dispose();}
});

test("Solid search prevents reversed dates from reaching SQLite and restores the previous page after clearing",async()=>{
  const view=mainHarness();
  const {document,window,reads,released,settle}=view;
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="after:2025-01-02 before:2025-01-02 ";
    input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(220);
    expect(reads).toHaveLength(1);
    expect(released).toEqual([reads[0]!.token]);
    expect(document.querySelector("#meeting-results [role=alert]")?.textContent).toContain("終了日");
    expect(document.querySelector(".meeting-row")).toBeNull();
    document.querySelector<HTMLButtonElement>(".filter-tag")!.click();await settle(10);
    expect(reads).toHaveLength(2);
    expect(document.querySelectorAll(".meeting-row")).toHaveLength(2);
  } finally {view.dispose();}
});

test("Solid filter panel combines projects and series and refreshes tag suggestions without accepting late results",async()=>{
  const pending=Promise.withResolvers<{items:string[];more:boolean}>();
  const lookups:string[]=[];
  const view=mainHarness({
    overview:async()=>({projects:["A","B"].map(id=>({id,name:id,instructions:""})),calendarEnabled:false,calendarSource:"mac",
      joinPlan:{capture:"off",liveCanvas:false},generation:{summaryStyle:"standard",chatConfigured:false,summaryConfigured:false,summaryImages:false}}),
    meeting:async({id})=>({...detail(id),metadata:{favorite:false,trashed:false,participants:"",projectId:null,
      event:{series:"series",event:"event",start:1,end:2,url:"",title:"Weekly",participants:""}}}),
    searchTags:async request=>{
      if (!("query" in request)) throw Error("unexpected exact lookup");
      lookups.push(request.query);
      return lookups.length===1 ? pending.promise : {items:["Design"+lookups.length],more:false};
    },
  });
  const {document,window,reads,changes,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(10);};
  try {
    await settle(10);
    await click(".meeting-row .row");
    const panel=document.querySelector("#meeting-filters")!;
    panel.dispatchEvent(Object.assign(new window.Event("toggle"),{newState:"open"}));await settle();
    await click(".filter-series input");
    await click(".facet-options button");
    await click(".facet-options button:nth-child(2)");
    expect(reads.at(-1)?.filter).toMatchObject({projects:["A","B"],series:"series"});
    await click(".facet-switch button:last-child");
    const field=document.querySelector<HTMLInputElement>(".facet-query input")!;
    field.value="des";
    field.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(140);
    pending.resolve({items:["old"],more:false});await settle();
    expect(document.querySelector(".facet-options")?.textContent).toBe("Design2");
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"meeting",id:"b"}}));await settle(140);
    expect(lookups).toEqual(["","des","des"]);
    field.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true,cancelable:true}));await settle(10);
    expect(reads.at(-1)?.filter).toMatchObject({projects:["A","B"],series:"series",tags:["Design3"]});
    await click(".filter-header button");
    expect(document.querySelector(".active-filters")).toBeNull();
  } finally {view.dispose();}
});

test("Solid search retries a failed tag resolution on Enter without opening the free text hit",async()=>{
  let attempts=0;
  const view=mainHarness({searchTags:async()=>{
    if (++attempts===1) throw Error("unavailable");
    return {items:["Design"],more:false};
  }});
  const {document,window,settle,reads}=view;
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.focus();
    input.value="tag:design";
    input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    const enter=()=>input.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    enter();await settle();
    expect(document.querySelector(".filters [role=alert]")?.textContent).toContain("unavailable");
    enter();await settle(10);
    expect(reads.at(-1)?.filter.tags).toEqual(["Design"]);
    expect(input.value).toBe("");
    expect(document.querySelector(".meeting-preview, .filters [role=alert]")).toBeNull();
  } finally {view.dispose();}
});

test("Solid sidebar waits for the current chat search, opens the matched message and keeps raw paging offsets",async()=>{
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["searchChats"]>>>();
  const calls:Parameters<MainAPI["searchChats"]>[0][]=[];
  const opened:Parameters<MainAPI["conversations"]>[0][]=[];
  const hit={target:{scope:"personal" as const,id:""},thread:"a",title:"one",position:41,excerpt:"visit notes",matchText:"visit",archived:false,updated:5};
  const view=mainHarness({
    readLibraryPage:async()=>({version:1,snapshot:{items:[],more:false}}),
    searchChats:async input=>{
      calls.push(input);
      if (input.query==="old") return late.promise;
      return input.offset ? {items:[hit,{...hit,thread:"b",title:"two"}],more:false} : {items:[hit,hit],more:true};
    },
    conversations:async input=>{opened.push(input);return {...conversation(input.thread!),last:41};},
  });
  const {document,window,settle}=view;
  Object.assign(window.HTMLElement.prototype,{scrollIntoView(){}});
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    const type=async(value:string)=>{
      input.value=value;
      input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    };
    input.focus();
    await type("old");await settle(165);
    await type("visit after:2026-01-01 ");
    input.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    await settle(220);
    late.resolve({items:[],more:false});await settle();
    expect(calls.at(-1)).toMatchObject({query:"visit",surface:"sidebar",from:new Date(2026,0,1).getTime()});
    expect(opened).toEqual([{id:"",scope:"personal",thread:"a",before:42}]);
    expect(document.querySelector(".main-chat article[data-match]")?.textContent).toContain("answer a");
    expect(document.querySelector(".chat-results mark")?.textContent).toBe("visit");
    document.querySelector<HTMLButtonElement>(".chat-results .quiet")!.click();await settle();
    expect(calls.at(-1)?.offset).toBe(2);
    expect(document.querySelectorAll(".chat-results .row")).toHaveLength(2);
    expect(document.querySelector(".chat-results .quiet")).toBeNull();
    await type("visit before:2025-12-01 ");await settle(210);
    expect(calls).toHaveLength(3);
  } finally {view.dispose();}
});

test("Solid main restores only retained drafts, separates meeting and personal chats and guards an active rename",async()=>{
  const opened:Parameters<MainAPI["mainChat"]>[0][]=[];
  const view=mainHarness({mainChat:async location=>{
    opened.push(location);
    return {workspace:"workspace",location,configured:true,detached:false};
  },conversations:async input=>({...conversation(input.thread!),messages:[]})});
  const {document,window,settle,changes}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    await click(".meeting-row .row");
    await click(".meeting-preview button");
    expect(opened[0]).toMatchObject({id:"a"});
    const field=document.querySelector<HTMLTextAreaElement>(".main-chat textarea")!;
    field.value="meeting draft";
    field.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    await click('.window-navigation [aria-label="個人チャット"]');
    expect(opened[1]).toMatchObject({id:"",scope:"personal"});
    expect(document.querySelector<HTMLTextAreaElement>(".main-chat textarea")!.value).toBe("");
    await click('.window-navigation [aria-label="ダッシュボード"]');
    await click('.window-navigation [aria-label="戻る"]');
    expect(opened.at(-1)).toEqual(opened[0]);
    expect(document.querySelector<HTMLTextAreaElement>(".main-chat textarea")!.value).toBe("meeting draft");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"N",metaKey:true,shiftKey:true}));await settle();
    expect(opened.at(-1)?.id).toBe("a");
    expect(opened.at(-1)?.thread).not.toBe(opened[0]!.thread);
    expect(document.querySelector<HTMLTextAreaElement>(".main-chat textarea")!.value).toBe("");
    changes.dispatchEvent(new CustomEvent("showMain",{detail:{view:"chat",location:{id:"a",thread:"b"}}}));await settle();
    await click('.main-chat [aria-label="会話名を変更"]');
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector(".main-chat input[aria-label=会話名]")).toBeTruthy();
    expect(document.querySelector(".toast")?.textContent).toContain("編集");
  } finally {view.dispose();}
});

test("Solid main reuses blank drafts, ignores late windows and reclaims the detached thread on request",async()=>{
  const delayed=Promise.withResolvers<Awaited<ReturnType<MainAPI["mainChat"]>>>();
  const requests:Parameters<MainAPI["mainChat"]>[0][]=[];
  let detached=true,attempts=0;
  const focused:string[]=[];
  const view=mainHarness({
    mainChat:async location=>{
      requests.push(location);
      if (requests.length===1) return delayed.promise;
      return {workspace:"workspace",location,configured:true,detached:detached && location.thread==="b"};
    },
    openChatWindow:async location=>{focused.push(location.thread);},
    reclaimChat:async()=>{
      if (++attempts===1) throw Error("still editing");
      detached=false;
    },
    conversations:async input=>({...conversation(input.thread!),messages:[]}),
    searchChats:async()=>({items:[{target:{scope:"personal",id:""},thread:"b",title:"Detached",updated:1,archived:false}],more:false}),
  });
  const {document,window,settle,changes}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const shortcut=async()=>{
    window.dispatchEvent(new window.KeyboardEvent("keydown",{metaKey:true,shiftKey:true,key:"N",cancelable:true}));await settle();
  };
  try {
    await settle(10);
    await shortcut();
    await click('.window-navigation [aria-label="ダッシュボード"]');
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="detached";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    await click('[data-scope="chats"]');await click(".chat-results button");
    delayed.resolve({workspace:"workspace",location:requests[0]!,configured:true,detached:false});await settle();
    expect(focused).toEqual(["b"]);
    expect(document.querySelector(".chat-elsewhere")).toBeTruthy();
    expect(document.querySelector(".main-chat textarea")).toBeNull();
    await click(".chat-elsewhere button:last-child");
    expect(document.querySelector(".main-chat [role=alert]")?.textContent).toContain("still editing");
    await click(".main-chat [role=alert] button");
    expect(attempts).toBe(2);
    expect(focused).toEqual(["b"]);
    expect(document.querySelector(".main-chat textarea")).toBeTruthy();
    const count=requests.length;
    await shortcut();
    expect(requests.length).toBe(count+1);
    expect(requests.at(-1)?.thread).toStartWith("draft:");
    const blank=document.querySelector(".main-chat textarea");
    document.querySelector<HTMLButtonElement>(".history-trigger")!.focus();
    changes.dispatchEvent(new Event("newChat"));await settle();
    expect(requests.length).toBe(count+1);
    expect(document.activeElement===blank).toBe(true);
  } finally {view.dispose();}
});

for (const unavailable of [false,true]) {
  test(`Solid ${unavailable ? "unavailable" : "detached"} chat starts drafts only for its meeting or personal owner`,async()=>{
    const opened:Parameters<MainAPI["mainChat"]>[0][]=[];
    const view=mainHarness({
      agentRoster:async()=>[storedBot],
      mainChat:async location=>{
        opened.push(location);
        if (unavailable && location.thread==="b") throw Error("missing");
        return {workspace:"workspace",location,configured:true,detached:location.thread==="b"};
      },
      openChatWindow:async()=>{},
    });
    const {changes,document,settle,window}=view;
    try {
      await settle(10);
      for (const target of [{id:"a",scope:undefined},{id:"",scope:"personal"},{id:"one",scope:"agent"}] as const) {
        const location={...target,thread:"b",position:7};
        changes.dispatchEvent(new CustomEvent("showMain",{detail:{view:"chat",location}}));await settle();
        expect(opened.at(-1)).toEqual(location);
        const button=[...document.querySelectorAll<HTMLButtonElement>(".main-chat button")].find(item=>item.textContent==="新しい会話");
        if (target.scope==="agent") {
          expect(!!button).toBe(false);
          const count=opened.length;
          changes.dispatchEvent(new Event("newChat"));
          window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"n",metaKey:true,shiftKey:true}));await settle();
          expect(opened).toHaveLength(count);
        } else {
          expect(!!button).toBe(true);
          if (unavailable) changes.dispatchEvent(new Event("newChat"));
          else button!.click();
          await settle();
          expect(opened.at(-1)).toEqual({...target,thread:expect.stringMatching(/^draft:/)});
        }
      }
    } finally {view.dispose();}
  });
}

test("Solid main drops stale history restoration and rejects a chat entry from another workspace",async()=>{
  const markers=Promise.withResolvers<Awaited<ReturnType<MainAPI["chatDraftMarkers"]>>>();
  let checking=false;
  const view=mainHarness({
    chatDraftMarkers:async()=>checking ? markers.promise : [],
    mainChat:async location=>({workspace:location.id==="a" ? "other" : "workspace",location,configured:true,detached:false}),
  });
  const {document,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    await click('.window-navigation [aria-label="個人チャット"]');
    await click('.window-navigation [aria-label="ダッシュボード"]');
    checking=true;
    await click('.window-navigation [aria-label="戻る"]');
    await click("#sidebar-meetings");await settle(10);
    await click(".meeting-row .row");await click(".meeting-preview button");
    markers.resolve([]);await settle();
    expect(document.querySelector(".main-chat [role=alert]")?.textContent).toContain("会話が見つかりません");
    expect(document.querySelector(".main-chat textarea")).toBeNull();
  } finally {view.dispose();}
});

for (const modal of [false,true]) {
  test(`Solid ${modal ? "command" : "sidebar"} chat search follows the next page unless focus moved while loading`,async()=>{
    const next=Promise.withResolvers<void>();
    const hit=(thread:string)=>({thread,title:thread,updated:1,target:{id:"a"},archived:false});
    const view=mainHarness({searchChats:async({offset=0})=>{
      if (offset===2) await next.promise;
      return offset ? {items:[hit("last"),hit("new")],more:false} : {items:[hit("first"),hit("last")],more:true};
    }});
    const {document,window,settle}=view;
    try {
      await settle(10);
      if (modal) {window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"f",metaKey:true}));await settle();}
      const panel=document.querySelector(modal ? ".search-dialog" : "aside")!;
      const input=panel.querySelector<HTMLInputElement>("#search")!;
      input.value="visit";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
      panel.querySelector<HTMLButtonElement>('[data-scope="chats"]')!.click();await settle();
      const key=(key:string)=>document.activeElement!.dispatchEvent(new window.KeyboardEvent("keydown",{key,bubbles:true,cancelable:true}));
      const last=panel.querySelectorAll<HTMLButtonElement>(".chat-results .row")[1]!;
      const more=panel.querySelector<HTMLButtonElement>(".chat-results .quiet")!;
      last.focus();key("ArrowDown");
      expect(document.activeElement===more).toBe(true);
      key("ArrowUp");
      expect(document.activeElement===last).toBe(true);
      key("ArrowDown");more.click();await settle();
      if (modal) input.focus();
      next.resolve();await settle();
      const added=panel.querySelectorAll(".chat-results .row")[2]!;
      expect(added.textContent).toContain("new");
      expect(document.activeElement===(modal ? input : added)).toBe(true);
    } finally {next.resolve();view.dispose();}
  });

  test(`Solid ${modal ? "command" : "sidebar"} search retains loaded chats while paging other results`,async()=>{
    const next=Promise.withResolvers<void>();
    const calls:Parameters<MainAPI["searchChats"]>[0][]=[];
    const view=mainHarness({
      readLibraryPage:async({filter})=>({version:1,snapshot:{
        items:[entry("hit")],more:!filter.offset,
        images:{items:[{...entry("hit"),shot:"shot-"+filter.imageOffset,captured:1,offsetMs:null,source:"ocr",matchText:"visit",excerpt:"visit"}],more:!filter.imageOffset},
        projects:{items:[{id:"project-"+filter.projectOffset,name:"visit",matchText:"visit"}],more:!filter.projectOffset},
      }}),
      searchChats:async input=>{
        calls.push(input);
        if (input.offset && modal) await next.promise;
        const thread=input.query+"-"+input.offset;
        return {items:[{target:{id:"a"},thread,title:thread,archived:false,updated:1}],more:!input.offset};
      },
    });
    const {document,window,settle}=view;
    try {
      await settle(10);
      if (modal) {window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"f",metaKey:true}));await settle(10);}
      const panel=document.querySelector(modal ? ".search-dialog" : "aside")!;
      const click=async(selector:string)=>{panel.querySelector<HTMLButtonElement>(selector)!.click();await settle(10);};
      const search=async(query:string)=>{
        const input=panel.querySelector<HTMLInputElement>("#search")!;
        input.value=query;input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
      };
      await search("visit");
      await click('[data-scope="chats"]');
      await click(".chat-results .quiet");
      for (const scope of ["meetings","images","projects"]) {
        await click(`[data-scope="${scope}"]`);
        await click(".paging button:last-child");
        expect(panel.querySelector<HTMLButtonElement>(".paging button:first-child")!.disabled).toBe(false);
      }
      next.resolve();
      await click('[data-scope="chats"]');await settle(170);
      expect(calls.map(item=>item.offset)).toEqual([0,1]);
      expect(panel.querySelectorAll(".chat-results .row")).toHaveLength(2);
      await search("visit after:2026-01-01 ");
      expect(calls.at(-1)).toMatchObject({query:"visit",from:new Date(2026,0,1).getTime(),offset:0});
      expect(panel.querySelectorAll(".chat-results .row:not(.quiet)")).toHaveLength(1);
      await search("other");
      expect(calls.at(-1)).toMatchObject({query:"other",offset:0});
      expect(panel.querySelector(".chat-results")?.textContent).not.toContain("visit");
    } finally {next.resolve();view.dispose();}
  });
}

test("Solid chat search keeps loaded threads and updates only the saved meeting name",async()=>{
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["searchChats"]>>>();
  const offsets:number[]=[];
  let writes=0;
  const item={thread:"one",target:{id:"a"},title:"query",label:"a",archived:false,updated:1};
  const view=mainHarness({
    edit:async()=>{if (++writes===1) throw Error("offline");},
    searchChats:async({offset})=>{
      offsets.push(offset ?? 0);
      if (offsets.length===3) return late.promise;
      if (offset===2) return {items:[{...item,thread:"three",label:"訪問当日"}],more:false};
      return offset ? {items:[{...item,thread:"two",target:{id:"b"},label:"b"}],more:true} : {items:[item],more:true};
    },
  });
  const {document,window,settle}=view;
  try {
    await settle(10);
    const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
    await click(".meeting-row .row");
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="query";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    await click('[data-scope="chats"]');
    await click(".chat-results .quiet");
    const labels=()=>Array.from(document.querySelectorAll(".chat-result-owner bdi"),el=>el.textContent);
    expect(labels()).toEqual(["a","b"]);
    const row=document.querySelector(".chat-results button");
    const title=document.querySelector<HTMLInputElement>(".meeting-title")!;
    title.focus();title.value=" 訪問の準備 ";title.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    expect(labels()).toEqual(["a","b"]);
    await click(".meeting-preview [role=alert] button");
    expect(labels()).toEqual(["訪問の準備","b"]);
    expect(document.querySelector(".chat-results button")===row).toBe(true);
    expect(offsets).toEqual([0,1]);
    await click(".chat-results .quiet");
    title.value="訪問当日";title.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(180);
    late.resolve({items:[{...item,thread:"three"}],more:false});await settle();
    expect(offsets).toEqual([0,1,2,2]);
    expect(labels()).toEqual(["訪問当日","b","訪問当日"]);
    expect(document.querySelector(".chat-results button")===row).toBe(true);
  } finally {view.dispose();}
});

test("Solid meeting refresh leaves a marked title untouched until it is confirmed",async()=>{
  const titles:string[]=[];
  const view=mainHarness({edit:async page=>{titles.push(page.title);}});
  const {document,window,settle,changes}=view;
  try {
    await settle(10);
    document.querySelector<HTMLButtonElement>(".meeting-row .row")!.click();await settle();
    const title=document.querySelector<HTMLInputElement>(".meeting-title")!;
    title.focus();
    title.dispatchEvent(new window.Event("compositionstart",{bubbles:true}));
    title.value="aほうもん";title.dispatchEvent(new window.Event("input",{bubbles:true}));
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();
    expect(title.value).toBe("aほうもん");
    expect(titles).toEqual([]);
    title.value="a訪問";title.dispatchEvent(new window.Event("compositionend",{bubbles:true}));await settle();
    expect(titles).toEqual(["a訪問"]);
    title.blur();await settle();title.focus();
    title.dispatchEvent(new window.Event("compositionstart",{bubbles:true}));
    title.value="a訪問あ";title.blur();await settle();
    expect(title.value).toBe("a訪問");
    expect(title.dataset.composing).toBeUndefined();
    expect(titles).toEqual(["a訪問"]);
  } finally {view.dispose();}
});

for (const extend of [false,true]) {
  test(`Solid chat refresh keeps Show more focused ${extend ? "and accepts Enter during refresh" : "when a new hit displaces the last row"}`,async()=>{
    const delayed=Promise.withResolvers<void>();
    const hits=Array.from({length:81},(_,i)=>({thread:String(i),title:"thread "+i,updated:1,target:{id:"a"},archived:false}));
    const calls:number[][]=[];
    const view=mainHarness({searchChats:async({offset=0,limit=40})=>{
      calls.push([offset,limit]);
      const items=hits.slice(offset,offset+limit);
      if (calls.length===2) await delayed.promise;
      return {items,more:offset+limit<hits.length};
    }});
    const {document,window,settle,changes}=view;
    const rows=()=>document.querySelectorAll<HTMLButtonElement>(".chat-results .row:not(.quiet)");
    const notify=()=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"projects"}}));
    try {
      await settle(10);
      const input=document.querySelector<HTMLInputElement>("#search")!;
      input.value="thread";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
      document.querySelector<HTMLButtonElement>('[data-scope="chats"]')!.click();await settle();
      const more=document.querySelector<HTMLButtonElement>(".chat-results .quiet")!;
      const last=rows()[39]!;
      (extend ? more : last).focus();
      hits.unshift({...hits[0]!,thread:"new",title:"thread new"});
      notify();await settle(180);
      expect(document.activeElement===(extend ? more : last)).toBe(true);
      if (extend) {
        more.click();await settle();
        expect(rows()).toHaveLength(80);
        expect(rows()[40]===last && document.activeElement===rows()[41]).toBe(true);
      }
      delayed.resolve();await settle();
      expect(rows()[0]?.textContent).toContain("thread new");
      expect(rows()).toHaveLength(extend ? 80 : 40);
      expect(document.activeElement===(extend ? rows()[41] : more)).toBe(true);
      if (!extend) {
        hits.splice(2);
        notify();await settle(180);
        expect(document.activeElement===rows()[1]).toBe(true);
        hits.splice(0);
        notify();await settle(180);
        expect(document.activeElement===input).toBe(true);
      }
      expect(calls).toEqual(extend ? [[0,40],[0,40],[0,80]] : [[0,40],[0,40],[0,40],[0,40]]);
    } finally {delayed.resolve();view.dispose();}
  });
}

test("Solid chat refresh transfers focus between Show more and Retry without stealing it from the search field",async()=>{
  let failed=false;
  const view=mainHarness({searchChats:async()=>{
    if (failed) throw Error("unavailable");
    return {items:[{thread:"a",title:"hit",updated:1,target:{id:"a"},archived:false}],more:true};
  }});
  const {document,window,settle,changes}=view;
  const refresh=async(fail:boolean)=>{
    failed=fail;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"projects"}}));
    await settle(180);
  };
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="hit";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    document.querySelector<HTMLButtonElement>('[data-scope="chats"]')!.click();await settle();
    document.querySelector<HTMLButtonElement>(".chat-results .quiet")!.focus();
    await refresh(true);
    expect(document.activeElement===document.querySelector("aside [role=alert] button")).toBe(true);
    await refresh(false);
    expect(document.activeElement===document.querySelector(".chat-results .quiet")).toBe(true);
    input.focus();await refresh(true);
    expect(document.activeElement===input).toBe(true);
  } finally {view.dispose();}
});

test("Solid chat refresh replaces loaded pages together and keeps the focused thread when a new hit arrives",async()=>{
  const hits=Array.from({length:119},(_,i)=>({thread:String(i),title:"thread "+i,updated:1,target:{id:"a"},archived:false}));
  const calls:number[][]=[];
  const last=Promise.withResolvers<void>();
  const view=mainHarness({
    searchChats:async({offset=0,limit=40})=>{
      calls.push([offset,limit]);
      if (offset===100 && calls.length===5) await last.promise;
      return {items:hits.slice(offset,offset+limit),more:offset+limit<hits.length};
    },
  });
  const {document,window,settle,changes}=view;
  const rows=()=>Array.from(document.querySelectorAll<HTMLButtonElement>(".chat-results .row:not(.quiet)"));
  const notify=()=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"conversation",target:{id:"a"},thread:"new"}}));
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="query";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    await click('[data-scope="chats"]');
    await click(".chat-results .quiet");
    await click(".chat-results .quiet");
    const focused=rows()[105]!;
    focused.focus();
    hits.unshift({...hits[0]!,thread:"new",title:"new hit"});
    notify();notify();await settle(180);
    expect(rows()).toHaveLength(119);
    expect(document.activeElement===focused).toBe(true);
    last.reject(Error("offline"));await settle();
    expect(rows()).toHaveLength(119);
    expect(rows()[0]?.textContent).toContain("thread 0");
    expect(document.activeElement===focused).toBe(true);
    expect(document.querySelector("aside [role=alert]")?.textContent).toContain("offline");
    document.querySelector<HTMLButtonElement>("aside [role=alert] button")!.focus();
    await click("aside [role=alert] button");
    expect(document.querySelector("aside [role=alert]")).toBeNull();
    expect(rows()).toHaveLength(120);
    expect(rows()[0]?.textContent).toContain("new hit");
    expect(document.activeElement===focused && rows()[106]===focused).toBe(true);
    hits.splice(1);
    notify();await settle(180);
    expect(rows()).toHaveLength(1);
    expect(calls).toEqual([[0,40],[40,40],[80,40],[0,100],[100,20],[0,100],[100,20],[0,100]]);
  } finally {last.resolve();view.dispose();}
});

test("Solid chat search retries a failed load more from the last displayed offset",async()=>{
  const offsets:number[]=[];
  const view=mainHarness({searchChats:async({offset=0})=>{
    offsets.push(offset);
    if (offsets.length===2) throw Error("unavailable");
    const items=Array.from({length:offset ? 1 : 40},(_,i)=>({thread:String(offset+i),title:"thread "+(offset+i),updated:1,target:{id:"a"},archived:false}));
    return {items,more:!offset};
  }});
  const {document,window,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="query";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    await click('[data-scope="chats"]');
    const first=document.querySelector(".chat-results .row");
    const more=document.querySelector<HTMLButtonElement>(".chat-results .quiet")!;
    more.focus();more.click();await settle();
    expect(document.querySelectorAll(".chat-results .row")).toHaveLength(40);
    const last=document.querySelectorAll<HTMLButtonElement>(".chat-results .row")[39]!;
    expect(document.activeElement===last).toBe(true);
    last.dispatchEvent(new window.KeyboardEvent("keydown",{key:"ArrowDown",bubbles:true}));
    expect(document.activeElement===document.querySelector("aside [role=alert] button")).toBe(true);
    await click("aside [role=alert] button");
    expect(document.querySelectorAll(".chat-results .row")).toHaveLength(41);
    expect(document.querySelector(".chat-results .row")===first).toBe(true);
    expect(document.activeElement===document.querySelectorAll(".chat-results .row")[40]).toBe(true);
    expect(offsets).toEqual([0,40,40]);
  } finally {view.dispose();}
});

test("Solid chat refresh includes a requested next page and ignores its late reply after a filter change",async()=>{
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["searchChats"]>>>();
  const calls:number[][]=[];
  const hit=(thread:string)=>({thread,title:thread,updated:1,target:{id:"a"},archived:false});
  const view=mainHarness({searchChats:async({query,offset=0,limit=40})=>{
    calls.push([offset,limit]);
    if (offset) return late.promise;
    if (query==="other") return {items:[hit("other")],more:false};
    return {items:Array.from({length:Math.min(42,limit)},(_,i)=>hit("visit "+i)),more:limit<42};
  }});
  const {document,window,settle,changes}=view;
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    const search=async(query:string)=>{
      input.value=query;input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    };
    await search("visit");
    document.querySelector<HTMLButtonElement>('[data-scope="chats"]')!.click();await settle();
    document.querySelector<HTMLButtonElement>(".chat-results .quiet")!.click();await settle();
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"projects"}}));await settle(180);
    expect(document.querySelectorAll(".chat-results .row")).toHaveLength(42);
    await search("other");
    late.resolve({items:[hit("obsolete")],more:false});await settle();
    expect(document.querySelectorAll(".chat-results .row")).toHaveLength(1);
    expect(document.querySelector(".chat-result-label bdi")?.textContent).toBe("other");
    expect(calls).toEqual([[0,40],[40,40],[0,80],[0,40]]);
  } finally {view.dispose();}
});

test("Solid chat search retries errors, keeps the focused hit during refresh and drops hidden searches",async()=>{
  let calls=0;
  const refresh=Promise.withResolvers<Awaited<ReturnType<MainAPI["searchChats"]>>>();
  const item={thread:"a",target:{id:"a"},title:"before",archived:false,updated:1};
  const view=mainHarness({searchChats:async()=>{
    if (++calls===1) throw Error("unavailable");
    return calls===2 ? {items:[item],more:false} : refresh.promise;
  }});
  const {document,window,settle,changes}=view;
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="query";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(210);
    document.querySelector<HTMLButtonElement>('[data-scope="chats"]')!.click();await settle();
    expect(document.querySelector("aside [role=alert]")?.textContent).toContain("unavailable");
    const retry=document.querySelector<HTMLButtonElement>("aside [role=alert] button")!;
    retry.focus();retry.click();await settle();
    expect(document.activeElement===input).toBe(true);
    const row=document.querySelector<HTMLButtonElement>(".chat-results .row")!;
    row.focus();
    const notify=()=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"conversation",target:item.target,thread:item.thread}}));
    notify();notify();await settle(175);
    expect(calls).toBe(3);
    expect(document.activeElement===row).toBe(true);
    refresh.resolve({items:[{...item,title:"after"}],more:false});await settle();
    expect(document.activeElement===row).toBe(true);
    expect(row.textContent).toContain("after");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"b",metaKey:true}));await settle();
    notify();await settle(175);
    expect(calls).toBe(3);
  } finally {view.dispose();}
});

test("Solid legacy summary recovery copies exact text and refuses to discard a replaced draft",async()=>{
  const copies:string[]=[];
  const view=mainHarness({copySummary:async input=>{copies.push(input.markdown);}});
  const {document,localStorage,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const key="document:a:summary",body="  保留中の要約\n  ";
  localStorage.setItem(key,JSON.stringify({body}));
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    await click(".summary-draft summary");await click(".summary-draft .actions > button");
    expect(copies).toEqual([body]);
    await click(".summary-draft .actions > button:nth-child(2)");
    localStorage.setItem(key,"newer");
    await click(".summary-draft dialog[open] button:last-child");
    expect(localStorage.getItem(key)).toBe("newer");
    expect(document.querySelector('[data-kind="summary"] [role=alert]')?.textContent).toContain("別の操作");
    expect(document.querySelector<HTMLTextAreaElement>(".summary-draft textarea")?.value).toBe(body);
  } finally {view.dispose();}
});

test("AI setup opens from a model-free summary without sending or losing instructions",async()=>{
  let sent=false;
  const view=mainHarness({models:async()=>[],generate:async()=>{sent=true;return "";}});
  const {document,window,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    await click(".summary-generation > button");
    const field=".summary-composer textarea",action=".summary-composer .actions button:last-child";
    const prompt=document.querySelector<HTMLTextAreaElement>(field)!;
    prompt.value="下書き";prompt.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    expect(document.querySelector(action)?.textContent).toBe("AI を設定");
    await click(action);
    expect(document.querySelector('.settings-dialog[open] [data-category="providers"]')).toBeTruthy();
    await click(".settings-dialog > .session button");
    await click(".summary-generation > button");
    expect(document.querySelector<HTMLTextAreaElement>(field)?.value).toBe("下書き");
    expect(sent).toBe(false);
  } finally {view.dispose();}
});

for (const defaultModel of [undefined,{provider:"Pi",model:"unity-missing"}]) test("AI setup opens settings for "+(defaultModel?.model ?? "no model"),async()=>{
  const view=chatHarness({models:async()=>[],conversations:async()=>({...conversation("a"),defaultModel})});
  try {
    await view.settle();
    const action=view.document.querySelector<HTMLButtonElement>(".composer-send")!;
    expect(action.textContent).toBe("AI を設定");
    view.type("/compact ");await view.settle();
    expect(action.disabled).toBe(false);
    action.click();await view.settle();
    expect(view.destinations).toEqual(["settings"]);
    const field=view.document.querySelector(".composer textarea")!;
    field.dispatchEvent(new view.window.KeyboardEvent("keydown",{key:"Enter",metaKey:true,bubbles:true}));
    await view.settle();
    expect(view.destinations).toEqual(["settings","settings"]);
  } finally {view.dispose();}
});

test("AI setup is independent of image errors and delivery capacity",async()=>{
  const view=chatHarness({models:async()=>[],chatDraft:async()=>({images:[],references:[],error:"read"}),
    conversations:async()=>({...conversation("a"),defaultModel:undefined,atCapacity:true})});
  try {
    await view.settle();
    const button=view.document.querySelector<HTMLButtonElement>(".composer-send")!;
    expect(button.disabled).toBe(false);
    button.click();await view.settle();
    view.document.querySelector("textarea")!.dispatchEvent(new view.window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    await view.settle();
    expect(view.destinations).toEqual(["settings","settings"]);
  } finally {view.dispose();}
});

test("outbox status shows capacity and allows dismissing unchanged compaction",async()=>{
  const commands:string[]=[];
  const view=chatHarness({
    conversations:async()=>({...conversation("a"),atCapacity:true}),
    chatOutbox:async()=>({queue:{items:[]},unchanged:!commands.length}),
    changeOutbox:async({command})=>{commands.push(command.action);},
  });
  try {
    await view.settle();
    expect(view.document.body.textContent).toContain("ほかの会話の回答");
    expect(view.document.body.textContent).toContain("圧縮できる新しい会話");
    await chatControls(view).click('.chat-running button[aria-label="閉じる"]');
    expect(commands).toEqual(["dismiss"]);
    view.notify("outbox");await view.settle();
    expect(view.document.body.textContent).not.toContain("圧縮できる新しい会話");
  } finally {view.dispose();}
});

test("chat failure shows why a reply is missing and only retries eligible requests",async()=>{
  const retry={attempt:"x",position:1};
  let failure:Conversation["failure"]={attempt:"x",status:"failed",detail:"offline"};
  const calls:unknown[]=[];
  const view=chatHarness({conversations:async()=>({...conversation("a"),failure}),
    refreshChat:async()=>({page:{...conversation("a"),failure},threads:[],atCapacity:false}),
    retryChat:async input=>{calls.push(input);return "a";}});
  const alert=()=>view.document.querySelector(".chat-failure");
  try {
    await view.settle();
    expect(alert()?.textContent).toContain("offline");
    expect(alert()?.textContent).toContain("新しい質問");
    expect(alert()?.querySelector("button")).toBeNull();
    failure={attempt:"x",status:"cancelled"};
    view.notify("conversation");await view.settle();
    expect(alert()?.textContent).toContain("中止");
    failure={attempt:"x",status:"interrupted",retry};
    view.notify("conversation");await view.settle();
    expect(alert()?.textContent).toContain("自動で再送");
    expect(calls).toBeEmpty();
    alert()!.querySelector("button")!.click();await view.settle();
    expect(calls).toMatchObject([{...retry,thread:"a"}]);
    failure=undefined;view.notify("conversation");await view.settle();
    expect(alert()).toBeNull();
  } finally {view.dispose();}
});

test("Solid summary checks image consent, rejects stale reviews and never falls back to the chat model",async()=>{
  const calls:unknown[]=[],reviews:unknown[]=[];
  let current:string|null=null,version=3;
  const model={provider:"test",model:"summary",thinking:"high" as const};
  const choice={primary:model};
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),documents:{summary:current,canvas:null},
      shots:[{id:"shot",created:1,version,recording:null,offsetMs:null,crop:null,recognized:true}]}),
    overview:async()=>({projects:[],calendarEnabled:false,calendarSource:"mac",joinPlan:{capture:"off",liveCanvas:false},
      generation:{summaryStyle:"brief",summaryConfigured:true,summaryModel:model,chatConfigured:true,summaryImages:true}}),
    models:async()=>[{...model,levels:["low","high"]},{provider:"test",model:"chat"}],
    document:async()=>({current,currentVersion:"v",body:"更新",history:[{id:"v",origin:"編集",created:1}]}),
    reviewSummaryImages:async input=>{
      reviews.push(input);
      return {revision:"approved-"+reviews.length,eligible:1,captions:0,vision:choice,summary:choice,
        candidates:[{id:"shot",created:1,version,offsetMs:null}]};
    },
    previewSummaryImage:async()=>{throw Error("unreadable");},
    generate:async input=>{calls.push(input);return "done";},
  });
  const {document,window,settle,changes}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const submit=".summary-composer .actions button:last-child",send=".review-buttons button:last-child";
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    await click(".summary-generation > button");
    const level=document.querySelector<HTMLSelectElement>(".summary-composer select")!;
    expect(level.value).toBe("high");
    level.value="low";level.dispatchEvent(new window.Event("change",{bubbles:true}));await settle();
    await click(submit);
    expect(reviews).toEqual([{id:"a",model:{...model,thinking:"low"}}]);
    expect(document.querySelector(".summary-review[open]")?.textContent).toContain("表示できなかった画像は送信しません");
    expect(document.querySelector<HTMLInputElement>(".review-strip input")?.checked).toBe(false);
    expect(calls).toHaveLength(0);
    version++;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();
    expect(document.querySelector(".review-buttons [role=alert]")?.textContent).toContain("画像が変更");
    expect(document.querySelector<HTMLButtonElement>(send)?.disabled).toBe(true);
    current="new";
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();
    expect(document.querySelector<HTMLButtonElement>(send)?.disabled).toBe(true);
    expect(document.querySelector(".review-buttons [role=alert]")?.textContent).toContain("新しい版");
    await click(".review-buttons button:first-of-type");await click(submit);
    await click(send);
    expect(calls).toEqual([{id:"a",base:"new",operation:"summary",prompt:"",detail:"brief",model:{...model,thinking:"low"},
      imageSelection:{revision:"approved-2",included:[]}}]);
  } finally {view.dispose();}
});

test("Solid export errors lead to Drive settings without signing in, enabling uploads or losing the previous link",async()=>{
  const checks:unknown[]=[],writes:unknown[]=[];
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),documents:{summary:"base",canvas:null},summaryDrives:{
      first:{runId:"last",pending:false,error:"upload failed",href:"previous",earlierIssues:[]},
    }}),
    document:async()=>({current:"base",currentVersion:"first",history:[],body:"saved"}),
    previewSummaryDrive:async()=>{throw Error("offline");},
    summaryDriveAccount:async input=>{checks.push(input);return "";},
    setSummaryDrive:async input=>{writes.push(input);return "";},
    uploadSummaryDrive:async input=>{writes.push(input);},
  });
  const {document,window,settle}=view;
  Object.assign(window.HTMLElement.prototype,{hidePopover(){}});
  const click=async(selector:string)=>{
    const button=document.querySelector<HTMLButtonElement>(selector);
    expect(button).toBeTruthy();button!.click();await settle();
  };
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    await click('.summary-menu[aria-label="書き出し"] button:nth-child(2)');
    expect(document.querySelector(".summary-delivery [role=alert]")?.textContent).toContain("offline");
    for (const source of [".summary-delivery",".summary-output"]) {
      await click(source+" [role=alert] button");
      expect(document.querySelector(".summary-delivery")).toBeNull();
      const row=document.querySelector('.settings-dialog[open] [data-setting="summary.autoDrive"]');
      expect(row).toBeTruthy();
      expect(row?.contains(document.activeElement)).toBe(true);
      await click(".settings-dialog > .session button");
      expect(document.querySelector(".summary-file")?.textContent).toContain("前回");
    }
    expect(checks).toEqual([{},{}]);
    expect(writes).toBeEmpty();
  } finally {view.dispose();}
});

test("Solid summary sharing opens AI accounts when the chat model is missing without sending the transcript",async()=>{
  const sent:unknown[]=[];
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),documents:{summary:"base",canvas:null}}),
    document:async()=>({current:"base",currentVersion:"first",history:[],body:"saved"}),
    previewReference:async()=>({title:"訪問",date:"2026-01-01",digest:"checked",body:"確定発話"}),
    shareSummary:async input=>{sent.push(input);return "returned";},
  });
  const {document,window,settle}=view;
  Object.assign(window.HTMLElement.prototype,{hidePopover(){}});
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    await click('.summary-menu[aria-label="書き出し"] button:last-child');
    expect(document.querySelector(".summary-delivery")?.textContent).toContain("チャットモデルを設定");
    await click(".summary-delivery .actions button:last-child");
    expect(document.querySelector(".summary-delivery")).toBeNull();
    expect(document.querySelector('.settings-dialog[open] [data-category="providers"]')).toBeTruthy();
    expect(sent).toBeEmpty();
  } finally {view.dispose();}
});

test("Solid Drive reviews bind the account, transcript and version, and keep prior verification issues visible",async()=>{
  const preview={runId:"review",email:"fixture@example.invalid",title:"訪問",digest:"body",images:2,mermaidBlocks:1,transcriptDigest:"lines"};
  const uploads:unknown[]=[],links:unknown[]=[];
  const history=["second","first"].map(id=>({id,created:1,origin:"編集"}));
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),documents:{summary:"base",canvas:null},summaryDrives:{
      first:{runId:"last",pending:false,href:"last",result:{href:"last",verified:true,transcriptVerified:false},
        earlierIssues:[{runId:"earlier",result:{href:"earlier",verified:false}}]},
    }}),
    document:async()=>({current:"base",currentVersion:"second",history,body:"saved"}),
    previewSummaryDrive:async()=>preview,
    uploadSummaryDrive:async input=>{uploads.push(input);},
    openViewLink:async input=>{links.push(input);},
  });
  const {document,window,settle}=view;
  Object.assign(window.HTMLElement.prototype,{hidePopover(){}});
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const menu='.summary-menu[aria-label="書き出し"]';
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    expect(document.querySelector(".summary-save-issues")).toBeNull();
    const field=document.querySelector<HTMLSelectElement>(".summary-history select")!;
    field.value="first";field.dispatchEvent(new window.Event("change",{bubbles:true}));await settle();
    expect(document.querySelector(".summary-output [role=alert]")?.textContent).toContain("文字起こし全文を確認できません");
    await click(".summary-save-issues button");await click(".summary-file");
    expect(links).toEqual([{href:"earlier"},{href:"last"}]);
    expect(document.querySelector(menu)?.textContent).not.toContain("チャットで共有");
    await click(menu+" button:nth-child(2)");
    expect(document.querySelector(".summary-delivery")?.textContent).toContain("fixture@example.invalid");
    await click(".summary-delivery .actions button:first-child");
    expect(uploads).toBeEmpty();
    await click(menu+" button:nth-child(2)");
    const submit=document.querySelector<HTMLButtonElement>(".summary-delivery .actions button:last-child")!;
    submit.click();submit.click();await settle();
    expect(uploads).toEqual([{id:"a",current:"base",revision:"first",runId:"review",email:preview.email,digest:"body",transcriptDigest:"lines"}]);
  } finally {view.dispose();}
});

test("Solid summary sharing requires a reviewed transcript and a currently available Drive service, then opens the returned meeting thread",async()=>{
  const service="system.ai.google_drive",overview=projectOverview([]);
  overview.generation.chatConfigured=true;
  const shared:unknown[]=[],opened:unknown[]=[];
  let hosts=["one","two"];
  const view=mainHarness({
    overview:async()=>overview,
    meeting:async({id})=>({...detail(id),documents:{summary:"base",canvas:null}}),
    document:async()=>({current:"base",currentVersion:"second",history:[],body:"saved"}),
    previewReference:async()=>({title:"訪問",date:"2026-01-01",digest:"checked",body:"確定発話"}),
    gateways:async()=>hosts.map(host=>({host,services:[service,"demo.other"]})),
    shareSummary:async input=>{shared.push(input);return "returned";},
    mainChat:async location=>{opened.push([location.id,location.thread]);return {workspace:"workspace",location,configured:true,detached:false};},
  });
  const {document,window,settle,changes}=view;
  Object.assign(window.HTMLElement.prototype,{hidePopover(){}});
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    await click('.summary-menu[aria-label="書き出し"] button:last-child');
    expect(document.querySelector(".summary-delivery pre")?.textContent).toBe("確定発話");
    const submit=document.querySelector<HTMLButtonElement>(".summary-delivery .actions button:last-child")!;
    expect(submit.disabled).toBe(true);
    await click(".summary-delivery .service-start");
    const field=document.querySelector<HTMLSelectElement>(".summary-delivery select")!;
    expect(field.textContent).not.toContain("demo.other");
    const choose=async(host:string)=>{
      field.value=host+"/"+service;field.dispatchEvent(new window.Event("change",{bubbles:true}));await settle();
    };
    await choose("one");expect(submit.disabled).toBe(false);
    hosts=["two"];
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences",providerAccounts:true}}));await settle();
    expect(submit.disabled).toBe(true);expect(shared).toBeEmpty();
    await choose("two");submit.click();submit.click();await settle();
    expect(shared).toEqual([{id:"a",summary:"base",transcript:"checked",external:{host:"two",service}}]);
    expect(opened).toEqual([["a","returned"]]);
  } finally {view.dispose();}
});

test("Solid summary binds a pending export to the viewed version and restores with the latest base",async()=>{
  const writes:unknown[]=[],restores:unknown[]=[],forgot:unknown[]=[],copies:unknown[]=[];
  const file=Promise.withResolvers<{name:string;token:string}>();
  const history=["second","first"].map(id=>({id,created:1,origin:"編集"}));
  let current="base",currentVersion="second",failRead=true;
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),documents:{summary:current,canvas:null}}),
    document:async({revision})=>{
      if (revision==="first" && failRead) throw Error("history unavailable");
      return {current,currentVersion,history,body:"# "+(revision ?? currentVersion)};
    },
    copySummary:async input=>{copies.push(input);},
    saveSummaryFile:async input=>{writes.push(input);return file.promise;},
    forgetSummaryFile:async input=>{forgot.push(input);},
    saveDocument:async input=>{
      restores.push(input);
      if (restores.length===1) throw Error("newer revision");
      currentVersion="first";current="restored";
      return {current,currentVersion,history,body:input.body};
    },
  });
  const {document,window,settle,changes}=view;
  Object.assign(window.HTMLElement.prototype,{hidePopover(){}});
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const select=async(value:string)=>{
    const field=document.querySelector<HTMLSelectElement>(".summary-history select")!;
    field.value=value;field.dispatchEvent(new window.Event("change",{bubbles:true}));await settle();
  };
  const menu='.summary-menu[aria-label="書き出し"]';
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    expect(document.querySelector(".summary h1")?.textContent).toBe("second");
    await select("first");
    expect(document.querySelector('[data-kind="summary"] [role="alert"]')?.textContent).toContain("現在の版に戻る");
    await click('[data-kind="summary"] [role="alert"] button:last-child');
    expect(document.querySelector(".summary h1")?.textContent).toBe("second");
    failRead=false;
    await select("first");
    await click('.summary-menu[aria-label="コピー"] button:first-child');
    expect(copies).toEqual([{markdown:"# first",html:undefined}]);
    await click(menu+" button:first-child");
    expect(writes).toEqual([{id:"a",current:"base",revision:"first",referenceImages:false}]);
    await select("");
    expect(document.querySelector(".summary h1")?.textContent).toBe("second");
    file.resolve({name:"first.md",token:"old"});await settle();
    expect(document.querySelector(".summary-file")).toBeNull();
    changes.dispatchEvent(new CustomEvent("summaryFile:a:second",{detail:{name:"second.md",token:"new"}}));await settle();
    expect(document.querySelector(".summary-file")?.textContent).toBe("second.md");
    await click(menu+" button:last-child");
    expect(forgot).toEqual([{id:"a",current:"base",revision:undefined,token:"new"}]);
    expect(document.querySelector(".summary-file")).toBeNull();
    await select("first");await click(".summary-tools .adopt");
    expect(document.querySelector('[data-kind="summary"] [role=alert]')?.textContent).toContain("newer revision");
    expect(document.querySelector(".summary h1")?.textContent).toBe("first");
    current="next";
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();
    await click(".summary-tools .adopt");
    expect(restores).toEqual(["base","next"].map(base=>({id:"a",base,kind:"summary",body:"# first",restoreFrom:"first"})));
    expect(document.querySelector(".summary-history")?.textContent).toContain("第1版 · 現在");
    expect(document.querySelector(".summary-tools .adopt")).toBeNull();
  } finally {view.dispose();}
});

test("Solid summary rejects late reads and keeps excluded images out of previews and rich copies",async()=>{
  const key="12345678-0000-0000-0000-000000000001";
  const delayed=Promise.withResolvers<Awaited<ReturnType<MainAPI["document"]>>>();
  const copies:string[]=[],images:string[]=[];
  let current="old",hidden=true,trashed=false;
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),documents:{summary:current,canvas:null},metadata:{favorite:false,trashed,participants:"",projectId:null},
      shots:[{id:key,created:1,version:1,crop:null,recording:null,offsetMs:null,recognized:true,hidden}]}),
    document:async()=>current==="old" ? delayed.promise : {current,currentVersion:"v",history:[{id:"v",created:1,origin:"編集"}],
      body:"# latest",imageMarkdown:"# latest\n\n![資料](dahlia://images/"+key+")",summaryImageIds:[key]},
    image:async({shot})=>{images.push(shot);return "blob:fixture";},
    copySummary:async({html})=>{copies.push(html ?? "");},
  });
  const {document,changes,window,settle}=view;
  Object.assign(window.HTMLElement.prototype,{hidePopover(){}});
  Object.assign(window,{IntersectionObserver:class {
    constructor(private notify:(entries:{isIntersecting:boolean}[])=>void) {}
    observe(){queueMicrotask(()=>this.notify([{isIntersecting:true}]));}
    disconnect(){}
  }});
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const refresh=async()=>{changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();};
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    current="new";await refresh();
    delayed.resolve({current:"old",body:"# stale",history:[]});await settle();
    expect(document.querySelector(".summary h1")?.textContent).toBe("latest");
    expect(document.querySelector(".summary")?.textContent).toContain("資料");
    expect(images).toBeEmpty();
    hidden=false;await refresh();
    expect(document.querySelector(".summary-image img")).toBeTruthy();
    expect(document.querySelector(".summary-references img")).toBeTruthy();
    await click('.summary-menu[aria-label="コピー"] button:nth-child(3)');
    expect(copies[0]).toContain("<strong>latest</strong>");
    expect(copies[0]).toContain("資料");
    expect(copies[0]).not.toContain("blob:fixture");
    trashed=true;await refresh();
    expect(document.querySelector(".summary-image,.summary-references")).toBeNull();
    expect(document.querySelector<HTMLButtonElement>('.summary-output button[aria-label="書き出し"]')?.disabled).toBe(true);
    trashed=false;await refresh();
    await click(".summary-image");
    expect(document.activeElement?.classList.contains("shot")).toBe(true);
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector(".summary h1")?.textContent).toBe("latest");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"]",metaKey:true}));await settle();
    expect(document.activeElement?.classList.contains("shot")).toBe(true);
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"[",metaKey:true}));await settle();
    await click(".summary-references button");
    expect(document.activeElement?.classList.contains("shot")).toBe(true);
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector(".summary h1")?.textContent).toBe("latest");
    await click('[aria-keyshortcuts="Meta+3"]');
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector(".home")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid main scopes Canvas reads to the selected meeting and keeps the viewer on revision changes",async()=>{
  let current="v1";
  const delayed=Promise.withResolvers<Awaited<ReturnType<MainAPI["document"]>>>();
  const opened:string[]=[];
  const reads:string[]=[];
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),documents:{summary:null,canvas:id==="a" ? current : null}}),
    document:async({id,kind})=>{
      reads.push(id+":"+kind);
      return current==="v3" ? delayed.promise : {current,body:current,history:[]};
    },
    showCanvas:async({id})=>{opened.push(id);},
  });
  const {document,changes,settle,window}=view;
  const key=async(key:string)=>{window.dispatchEvent(new window.KeyboardEvent("keydown",{key,metaKey:true}));await settle();};
  const change=async(version:string)=>{
    current=version;changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"canvas",id:"a"}}));await settle();
  };
  const rows=()=>document.querySelectorAll<HTMLButtonElement>(".meeting-row button.row");
  try {
    await settle(10);
    rows()[0]!.click();await settle();
    expect(reads).toBeEmpty();
    await key("5");
    const viewer=document.querySelector(".meeting-preview iframe");
    expect(viewer).toBeTruthy();
    await change("v2");
    expect(document.querySelector(".meeting-preview iframe")).toBe(viewer);
    document.querySelector<HTMLButtonElement>('.canvas-actions button[aria-label="別ウィンドウで開く"]')!.click();
    expect(opened).toEqual(["a"]);
    await change("v3");
    rows()[1]!.click();await settle();
    await key("5");
    delayed.resolve({current:"v3",body:"late",history:[]});await settle();
    expect(document.querySelector(".canvas-waiting")).toBeTruthy();
    expect(document.querySelector("iframe")).toBeNull();
    expect(reads).toEqual(["a:canvas","a:canvas","a:canvas"]);
    await key("2");
    expect(document.querySelector(".meeting-note")?.textContent).toBe("note b");
  } finally {view.dispose();}
});

test("Solid dashboard ignores stale updates and project history restores the page after opening a meeting",async()=>{
  const project={id:"p",name:"訪問",instructions:""};
  const stale=Promise.withResolvers<Awaited<ReturnType<MainAPI["recents"]>>>();
  let recentReads=0,storageReads=0;
  const pages:number[]=[];
  const view=mainHarness({
    recents:async()=>++recentReads===1 ? stale.promise : {meetings:[entry("a")],projects:[project]},
    storageBytes:async()=>{storageReads++;return {recordings:1000,database:5,backups:0,ai:0,other:2};},
    overview:async()=>({projects:[project],calendarEnabled:false,calendarSource:"mac",joinPlan:{capture:"off",liveCanvas:false},
      generation:{summaryStyle:"standard",chatConfigured:false,summaryConfigured:false,summaryImages:false}}),
    projectMeetings:async({offset})=>{
      pages.push(offset);
      return {items:[{id:"b",title:"page "+offset,date:1}],more:!offset};
    },
  });
  const {document,changes,settle,window}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const changed=async(kind:string)=>{changes.dispatchEvent(new CustomEvent("changed",{detail:{kind,id:"a"}}));await settle();};
  try {
    await settle(10);
    await changed("recordingStatus");
    expect(recentReads).toBe(1);
    await changed("meeting");
    stale.resolve({meetings:[entry("late")],projects:[]});await settle();
    expect(document.querySelector(".home .recent-meeting bdi")?.textContent).toBe("a");
    await click(".storage-summary");
    expect(document.querySelectorAll(".storage-breakdown dt")).toHaveLength(5);
    await click(".storage-summary");
    expect(document.querySelector(".storage-breakdown")).toBeNull();
    expect(storageReads).toBe(1);
    await click(".home section:last-child button.row");
    expect(document.querySelector(".workspace-overview h2")?.textContent).toBe("訪問");
    await click(".workspace-overview .paging button:last-child");
    expect(document.querySelector(".workspace-overview .recent-meeting")?.textContent).toContain("page 40");
    await click(".workspace-overview .recent-meeting");
    await changed("meeting");
    expect(document.querySelector<HTMLInputElement>(".meeting-preview .meeting-title")?.value).toBe("b");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"[",metaKey:true}));await settle();
    expect(pages).toEqual([0,40,40]);
    expect(recentReads).toBe(2);
    await click(".workspace-overview .paging button:first-child");
    expect(pages.at(-1)).toBe(0);
  } finally {view.dispose();}
});

test("Solid project search keeps the query through retry, navigation and a late project response",async()=>{
  const project={id:"p",name:"訪問",instructions:""};
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["projectMeetings"]>>>();
  const requests:string[]=[];
  const view=mainHarness({
    overview:async()=>({projects:[project],calendarEnabled:false,calendarSource:"mac",joinPlan:{capture:"off",liveCanvas:false},
      generation:{summaryStyle:"standard",chatConfigured:false,summaryConfigured:false,summaryImages:false}}),
    readLibraryPage:async()=>({version:1,snapshot:{items:[],more:false,projects:{items:[{...project,matchText:"訪問"}],more:false}}}),
    projectMeetings:async({id})=>{
      requests.push(id);
      if (requests.length===1) throw Error("busy");
      if (id==="p") return late.promise;
      return {items:[{id:"a",title:"Other",date:1}],more:false};
    },
  });
  const {document,window,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="訪問";input.dispatchEvent(new window.Event("input",{bubbles:true}));
    await settle(220);
    await click("#meeting-results button.row");
    expect(document.querySelector(".workspace-overview [role=alert]")?.textContent).toContain("busy");
    await click(".workspace-overview [role=alert] button");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"2",ctrlKey:true}));await settle();
    await click(".workspace-overview button.row");
    late.resolve({items:[],more:false});await settle();
    expect(requests).toEqual(["p","p","unassigned"]);
    expect(document.querySelector(".breadcrumbs")?.textContent).toBe("ワークスペース");
    expect(document.querySelector(".workspace-overview .recent-meeting")?.textContent).toContain("Other");
    expect(input.value).toBe("訪問");
  } finally {view.dispose();}
});

const projectOverview=(projects:Awaited<ReturnType<MainAPI["overview"]>>["projects"]):Awaited<ReturnType<MainAPI["overview"]>>=>({
  projects,calendarEnabled:false,calendarSource:"mac",joinPlan:{capture:"off",liveCanvas:false},
  generation:{summaryStyle:"standard",chatConfigured:false,summaryConfigured:false,summaryImages:false},
});

test("Solid project editor keeps the original revision and unsaved input on conflict, and confirms removal separately",async()=>{
  const expected={id:"p",name:"準備",instructions:"original",appearance:{icon:"work",color:"blue"} as const};
  let source=expected;
  const pending=Promise.withResolvers<string>();
  const saves:Parameters<MainAPI["project"]>[0][]=[];
  const removals:Parameters<MainAPI["removeProject"]>[0][]=[];
  const view=mainHarness({
    overview:async()=>projectOverview([source]),
    project:input=>{saves.push(input);return pending.promise;},
    removeProject:async input=>{removals.push(input);},
  });
  const {window,document,changes,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const cancel=async()=>{document.querySelector("dialog")!.dispatchEvent(new window.Event("cancel",{cancelable:true}));await settle();};
  const reload=()=>changes.dispatchEvent(new Event("canReload",{cancelable:true}));
  const edit='.catalog-item [aria-label="プロジェクトを編集"]';
  try {
    await settle(10);
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"2",ctrlKey:true}));await settle();
    await click(edit);
    expect(reload()).toBe(false);
    const name=document.querySelector<HTMLInputElement>(".project-name input[name=name]")!;
    name.value="作業中";name.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    source={...expected,name:"更新後",instructions:"new"};
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"projects"}}));await settle();
    expect(name.value).toBe("作業中");
    const form=document.querySelector(".editor-dialog form")!;
    for (let i=0;i<2;i++) form.dispatchEvent(new window.Event("submit",{cancelable:true,bubbles:true}));
    await cancel();
    expect(saves).toEqual([{id:"p",expected,name:"作業中",instructions:"original",appearance:expected.appearance}]);
    pending.reject(Error("conflict"));await settle();
    expect(document.querySelector("dialog[open] [role=alert]")?.textContent).toContain("conflict");
    expect(name.value).toBe("作業中");
    await cancel();
    await click(".editor-dialog-actions button:first-child");
    expect(document.querySelector(".project-name input[name=name]")===name).toBe(true);
    await cancel();
    await click(".editor-remove");
    expect(reload()).toBe(true);
    await click(edit);
    await click(".project-delete button");
    await cancel();
    expect(removals).toBeEmpty();
    await click(".project-delete button");
    await click(".editor-remove");
    expect(removals).toEqual([{id:"p",expected:source}]);
    expect(document.querySelector("dialog[open]")).toBeNull();
  } finally {view.dispose();}
});

test("Solid project catalog keeps local search and sort on return and never mixes pinned projects into meeting shortcuts",async()=>{
  const items=[{id:"z",name:"Test 11",instructions:""},{id:"a",name:"Test 2",instructions:""}];
  let pinned=false,reads=0;
  const view=mainHarness({
    overview:async()=>projectOverview([items[0]!,pinned ? {...items[1]!,pinned:true} : items[1]!]),
    projectActivity:async()=>{reads++;return [{id:"z",count:2,latest:12},{id:"a",count:1,latest:10}];},
    pinProject:async input=>{pinned=input.pinned;view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"projects"}}));},
  });
  const {window,document,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const names=()=>Array.from(document.querySelectorAll(".catalog-item bdi"),node=>node.textContent);
  try {
    await settle(10);
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"2",ctrlKey:true}));await settle();
    expect(names()).toEqual(["Test 11","Test 2"]);
    const input=document.querySelector<HTMLInputElement>(".catalog-toolbar input")!;
    input.focus();input.value="Ｔｅｓｔ";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    expect(document.activeElement===input).toBe(true);
    await click(".catalog-toolbar button");
    expect(names()).toEqual(["Test 2","Test 11"]);
    expect(reads).toBe(1);
    await click(".catalog-item .project-actions button");
    expect(document.querySelector(".pinned-project")?.textContent).toBe("Test 2");
    await click(".pinned-project");
    expect(document.querySelector(".project-heading")?.textContent).toBe("Test 2");
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector<HTMLInputElement>(".catalog-toolbar input")?.value).toBe("Ｔｅｓｔ");
    expect(document.querySelector(".catalog-toolbar button")?.getAttribute("aria-pressed")).toBe("true");
    document.querySelector("#search")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"1",metaKey:true,bubbles:true,cancelable:true}));await settle();
    expect(document.querySelector<HTMLInputElement>(".meeting-preview .meeting-title")?.value).toBe("a");
    await click('.window-navigation [aria-label="戻る"]');
    await click(".catalog-item .project-actions button");
    expect(document.querySelector(".pinned-project")).toBeNull();
  } finally {view.dispose();}
});

test("Solid project month drops a late month, remembers the workspace mode and restores the selected day and page",async()=>{
  const months:number[]=[];
  const pages:Parameters<MainAPI["projectMeetings"]>[0][]=[];
  const delayed=Promise.withResolvers<Awaited<ReturnType<MainAPI["projectMonth"]>>>();
  const view=mainHarness({
    overview:async()=>projectOverview([{id:"p",name:"Visit",instructions:""}]),
    projectMonth:async({month})=>{
      months.push(month);
      if (months.length===1) return delayed.promise;
      return [{day:1,count:41,meetings:[{id:"x",date:month,title:"First"}]}];
    },
    projectMeetings:async input=>{
      pages.push(input);
      return {items:[{id:"x",title:"Page "+input.offset,date:1}],more:!input.offset};
    },
  });
  const {window,document,settle,localStorage}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"2",ctrlKey:true}));await settle();
    await click(".catalog-item button.row");
    await click(".project-mode button:last-child");
    expect(localStorage.getItem("project-display:workspace")).toBe("month");
    await click('.month-picker [aria-label="前の月"]');
    delayed.resolve([]);await settle();
    expect(months[1]!).toBeLessThan(months[0]!);
    expect(document.querySelector(".day-meeting")?.textContent).toBe("First");
    await click(".day-more");
    expect(pages.at(-1)).toMatchObject({day:months[1],offset:0});
    await click(".project-day .paging button:last-child");
    expect(months).toHaveLength(2);
    await click(".project-day .recent-meeting");
    expect(document.querySelector<HTMLInputElement>(".meeting-preview .meeting-title")?.value).toBe("x");
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector("dialog[open] .recent-meeting")?.textContent).toContain("Page 40");
    expect(pages.at(-1)).toMatchObject({id:"p",day:months[1],offset:40});
    await click(".project-day .day-heading button");
    expect(document.querySelector("dialog")).toBeNull();
    await click(".project-back");
    await click(".catalog-item button.row");
    expect(months.at(-1)).toBe(months[0]);
    await click(".project-mode button");
    expect(localStorage.getItem("project-display:workspace")).toBe("list");
    expect(pages.at(-1)?.day).toBeUndefined();
  } finally {view.dispose();}
});

test("sidebar switches personal drafts in the dock without replacing the meeting or moving its history",async()=>{
  const view=botHarness({});
  const {document,click,settle,type,changes,localStorage}=view;
  const input=()=>document.querySelector<HTMLTextAreaElement>(".chat-dock textarea");
  const current=()=>document.querySelector("aside [data-draft][aria-current=true]")?.textContent;
  try {
    await settle(10);await click(".meeting-row .row");
    const meeting=document.querySelector(".meeting-preview")!;
    localStorage.setItem("chat:personal:workspace","a");
    await click("#sidebar-chat");await click(".dock-toggle");
    await click("aside .thread-create");
    const blank=input();
    expect(blank).toBeTruthy();
    expect(document.querySelector("aside .thread-create:enabled")).toBeNull();
    changes.dispatchEvent(new Event("newChat"));await settle();
    expect(input()===blank).toBe(true);
    await type(".chat-dock textarea","First draft");
    expect(current()).toContain("First draft");
    await click("aside .thread-create");
    expect(input()?.value).toBe("");
    await type(".chat-dock textarea","Second draft");
    expect(current()).toContain("Second draft");
    await click("aside [data-draft][aria-current=false]");
    expect(input()?.value).toBe("First draft");
    await click("aside [data-choice]:not([data-draft])");
    expect(document.querySelector(".chat-dock article")?.textContent).toContain("question a");
    expect(document.querySelector(".meeting-preview")===meeting).toBe(true);
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector(".home")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid chat dock keeps one personal editor across meetings, shortcuts, expansion and history",async()=>{
  const opened:Parameters<MainAPI["mainChat"]>[0][]=[];
  const view=mainHarness({
    mainChat:async location=>{opened.push(location);return {workspace:"workspace",location,configured:true,detached:false};},
    conversations:async input=>({...conversation(input.thread!),messages:[],activeThread:"b"}),
  });
  const {document,window,settle,changes,localStorage}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const key=async(key:string)=>{window.dispatchEvent(new window.KeyboardEvent("keydown",{key,metaKey:true,shiftKey:true,cancelable:true}));await settle();};
  const question=()=>document.querySelector<HTMLTextAreaElement>(".composer textarea")!;
  try {
    await settle(10);
    await click(".meeting-row .row");
    const meeting=document.querySelector(".meeting-preview");
    await key("B");
    expect(opened).toEqual([{id:"",scope:"personal",thread:"b"}]);
    await key("N");
    expect(opened).toHaveLength(2);
    expect(opened[1]).toMatchObject({id:"",scope:"personal"});
    expect(opened[1]!.thread).toStartWith("draft:");
    const field=question();
    field.value="panel draft";field.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    expect(document.querySelector(".meeting-preview")===meeting).toBe(true);
    await click(".meeting-row:nth-last-child(1) .row");
    expect(question()===field).toBe(true);
    expect(document.querySelector<HTMLInputElement>(".meeting-preview .meeting-title")?.value).toBe("b");
    await click(".dock-toggle");
    expect(document.querySelector(".chat-dock")).toBeNull();
    expect(document.querySelector("main")?.style.getPropertyValue("--side-dock-width")).toBe("");
    await click(".dock-toggle");
    expect(question().value).toBe("panel draft");
    expect(localStorage.getItem("chat:personal:workspace")).toBe(opened[1]!.thread);
    await click(".expand-chat");
    expect(document.querySelector(".dock-toggle,.chat-dock")).toBeNull();
    expect(document.querySelectorAll(".composer")).toHaveLength(1);
    expect(question().value).toBe("panel draft");
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector<HTMLInputElement>(".meeting-preview .meeting-title")?.value).toBe("b");
    expect(question().value).toBe("panel draft");
    await click(".meeting-preview button");
    expect(document.querySelector(".dock-toggle,.chat-dock")).toBeNull();
    expect(question().value).toBe("");
    await click('.window-navigation [aria-label="戻る"]');
    expect(question().value).toBe("panel draft");
    const count=opened.length;
    changes.dispatchEvent(new Event("newChat"));await settle();
    expect(opened).toHaveLength(count+1);
    expect(opened.at(-1)?.scope).toBe("personal");
    expect(question().value).toBe("");
  } finally {view.dispose();}
});

test("Solid chat dock cancels delayed selection and waits for explicit reclaim of an external conversation",async()=>{
  const first=Promise.withResolvers<Conversation>();
  const requests:string[]=[];
  let detached=true;
  const view=mainHarness({
    conversations:async input=>input.thread===undefined ? first.promise : conversation(input.thread),
    mainChat:async location=>{requests.push(location.thread);return {workspace:"workspace",location,configured:true,detached};},
    openChatWindow:async()=>{throw Error("unexpected focus");},
    reclaimChat:async()=>{detached=false;},
  });
  const {document,settle,localStorage}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    await click(".dock-toggle");await click(".dock-toggle");
    localStorage.setItem("chat:personal:workspace","b");
    await click(".dock-toggle");
    first.resolve(conversation("a"));await settle();
    expect(requests).toEqual(["b"]);
    expect(document.querySelector(".chat-dock .chat-elsewhere")).toBeTruthy();
    expect(document.querySelector(".chat-dock textarea,.chat-dock [role=alert]")).toBeNull();
    await click(".chat-elsewhere .actions button:last-child");
    expect(document.querySelector(".chat-dock .composer textarea")).toBeTruthy();
    await click(".dock-thread-title");
    expect(document.querySelector("dialog[open]")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid new chat menu recovers from unavailable and detached panel conversations without taking over their window",async()=>{
  const opened:string[]=[];
  const view=mainHarness({
    mainChat:async location=>{
      opened.push(location.thread);
      if (opened.length===1) throw Error("missing");
      return {workspace:"workspace",location,configured:true,detached:opened.length===2};
    },
    openChatWindow:async()=>{throw Error("unexpected focus");},
    reclaimChat:async()=>{throw Error("unexpected reclaim");},
  });
  const {document,localStorage,changes,settle}=view;
  const start=async()=>{changes.dispatchEvent(new Event("newChat"));await settle();};
  try {
    await settle(10);
    localStorage.setItem("chat:personal:workspace","missing");
    document.querySelector<HTMLButtonElement>(".dock-toggle")!.click();await settle();
    expect(document.querySelector(".chat-dock [role=alert]")?.textContent).toContain("missing");
    document.body.inert=true;
    await start();expect(opened).toEqual(["missing"]);
    document.body.inert=false;
    await start();
    expect(document.querySelector(".chat-dock .chat-elsewhere")).toBeTruthy();
    await start();
    expect(opened).toHaveLength(3);
    expect(opened[2]).toStartWith("draft:");
    expect(document.querySelector(".chat-dock .composer textarea")).toBeTruthy();
    expect(document.querySelector(".chat-dock [role=alert]")).toBeNull();
  } finally {view.dispose();}
});

test("Solid dock holds navigation during recovery writes, coalesces edits and retries a failed handoff",async()=>{
  const first=Promise.withResolvers<void>();
  const edits:Parameters<ChatAPI["changeChatDraft"]>[0]["change"][]=[];
  let recovered=true;
  const view=mainHarness({
    chatDraft:async()=>({images:[],references:[],recovery:recovered ? {prompt:"before",fresh:false} : undefined}),
    changeChatDraft:async({change})=>{
      edits.push(change);
      if (edits.length===1) await first.promise;
      if (edits.length===2) throw Error("offline");
      recovered=false;
    },
  });
  const {document,localStorage,changes,settle,window}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const question=()=>document.querySelector<HTMLTextAreaElement>(".chat-dock .composer textarea")!;
  const reload=()=>changes.dispatchEvent(new Event("canReload",{cancelable:true}));
  try {
    await settle(10);
    localStorage.setItem("chat:personal:workspace","a");
    await click(".dock-toggle");
    expect(question().value).toBe("before");
    for (const text of ["one","two","three"]) {
      question().value=text;question().dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    }
    expect(edits).toEqual([{action:"recovery",text:null}]);
    expect(question().disabled).toBe(false);
    expect(document.querySelector<HTMLButtonElement>(".expand-chat")?.disabled).toBe(true);
    changes.dispatchEvent(new Event("newChat"));await settle();
    await click(".dock-toggle");
    expect(question().value).toBe("three");
    expect(reload()).toBe(false);
    first.resolve();await settle();
    expect(document.querySelector(".chat-dock [role=alert]")?.textContent).toContain("下書きを保存できません");
    expect(document.querySelector<HTMLButtonElement>(".expand-chat")?.disabled).toBe(true);
    await click(".dock-toggle");
    expect(question().value).toBe("three");
    expect(reload()).toBe(false);
    await click(".chat-dock [role=alert] button");
    expect(edits).toHaveLength(3);
    expect(document.querySelector(".chat-dock [role=alert]")).toBeNull();
    expect(reload()).toBe(true);
    await click(".dock-toggle");await click(".dock-toggle");
    expect(question().value).toBe("three");
  } finally {view.dispose();}
});

test("Solid project meeting journals committed input, serializes title saves and waits for the newest edit before navigating",async()=>{
  const first=Promise.withResolvers<void>(),last=Promise.withResolvers<void>();
  const edits:Parameters<MainAPI["edit"]>[0][]=[];
  const drafts:(string|undefined)[]=[];
  const view=mainHarness({
    overview:async()=>projectOverview([{id:"project",name:"訪問",instructions:""}]),
    draft:async({project})=>{
      drafts.push(project);
      return {...detail("new"),meeting:{...entry("new"),title:"",note:"",initialProject:project}};
    },
    edit:async page=>{edits.push(page);await (edits.length===1 ? first : last).promise;},
    meeting:async({id})=>({...detail(id),meeting:{...entry(id),title:edits.at(-1)?.title ?? "",note:""}}),
  });
  const {document,changes,window,localStorage,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const journal=()=>localStorage.getItem("pending-edit:workspace");
  try {
    await settle(10);
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"2",ctrlKey:true}));await settle();
    await click('.catalog-item [aria-label="このプロジェクトに会議を作成"]');
    const title=document.querySelector<HTMLInputElement>(".meeting-title")!;
    expect(document.activeElement===title).toBe(true);
    const type=async(text:string)=>{title.value=text;title.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();};
    title.dispatchEvent(new window.Event("compositionstart",{bubbles:true}));
    await type("ほう");
    expect(edits).toHaveLength(0);
    expect(journal()).toBeNull();
    title.value="訪問";title.dispatchEvent(new window.Event("compositionend",{bubbles:true}));await settle();
    await type("訪問先");await type("訪問先の打ち合わせ");
    expect(edits.map(item=>item.title)).toEqual(["訪問"]);
    expect(JSON.parse(journal()!)).toMatchObject({id:"new",title:"訪問先の打ち合わせ",initialProject:"project",only:"title"});
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences"}}));await settle();
    expect(drafts).toEqual(["project"]);
    expect(changes.dispatchEvent(new Event("canReload",{cancelable:true}))).toBe(false);
    await click('.window-navigation [aria-label="戻る"]');
    first.resolve();await settle();
    expect(edits.map(item=>item.title)).toEqual(["訪問","訪問先の打ち合わせ"]);
    expect(title.isConnected).toBe(true);
    expect(title.value).toBe("訪問先の打ち合わせ");
    last.resolve();await settle();
    expect(journal()).toBeNull();
    expect(document.querySelector(".catalog-item")).toBeTruthy();
    await click('.window-navigation [aria-label="進む"]');
    expect(document.querySelector<HTMLInputElement>(".meeting-title")?.value).toBe("訪問先の打ち合わせ");
    expect(drafts).toEqual(["project"]);
  } finally {view.dispose();}
});

test("Solid File menu opens personal chat from a meeting and keeps the editor until IME confirmation",async()=>{
  const opened:Parameters<MainAPI["mainChat"]>[0][]=[];
  const view=mainHarness({
    mainChat:async location=>{opened.push(location);return {workspace:"workspace",location,configured:true,detached:false};},
  });
  const {window,document,changes,settle}=view;
  const meeting=()=>changes.dispatchEvent(new CustomEvent("openMeeting",{detail:{start:false}}));
  try {
    await settle(10);
    document.querySelector<HTMLButtonElement>(".meeting-row .row")!.click();await settle();
    expect(document.querySelector(".meeting-title")).toBeTruthy();
    changes.dispatchEvent(new Event("newChat"));await settle();
    expect(opened).toMatchObject([{id:"",scope:"personal"}]);
    const field=document.querySelector<HTMLTextAreaElement>(".main-chat .composer textarea")!;
    field.focus();
    field.dispatchEvent(new window.Event("compositionstart",{bubbles:true}));
    field.value="ほうもん";field.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    changes.dispatchEvent(new Event("newChat"));meeting();await settle();
    expect(field.isConnected).toBe(true);
    expect(field.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true,cancelable:true}))).toBe(true);
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"n",metaKey:true}));await settle();
    expect(document.activeElement===field).toBe(true);
    field.value="訪問";field.dispatchEvent(new window.Event("input",{bubbles:true}));
    field.dispatchEvent(new window.Event("compositionend",{bubbles:true}));await settle();
    meeting();await settle();
    expect(document.querySelector(".meeting-title")).toBeTruthy();
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"[",metaKey:true}));await settle();
    expect(document.querySelector<HTMLTextAreaElement>(".main-chat .composer textarea")?.value).toBe("訪問");
  } finally {view.dispose();}
});

test("Solid new meeting menu, shortcut and page actions leave blank drafts out of history and preserve failed saves for retry",async()=>{
  let calls=0,attempts=0;
  const view=mainHarness({
    draft:async()=>({...detail("empty"),meeting:{...entry("empty"+(++calls)),title:"",note:""}}),
    edit:async()=>{if (++attempts===1) throw Error("offline");},
  });
  const {document,changes,window,localStorage,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    const open=async(start:boolean)=>{changes.dispatchEvent(new CustomEvent("openMeeting",{detail:{start}}));await settle();};

    await open(false);
    expect(document.querySelector(".meeting-title")).toBeTruthy();
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector<HTMLButtonElement>('.window-navigation [aria-label="進む"]')?.disabled).toBe(true);
    await click(".home header button");
    await settle(12);
    expect(document.activeElement?.matches(".notes .dahlia-document")).toBe(true);
    await click("aside button.new");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"n",metaKey:true}));await settle();
    expect(calls).toBe(4);
    expect(attempts).toBe(0);
    const title=document.querySelector<HTMLInputElement>(".meeting-title")!;
    title.value="保存する会議";title.dispatchEvent(new window.Event("input",{bubbles:true}));title.blur();await settle();
    expect(document.querySelector(".meeting-preview [role=alert]")?.textContent).toContain("offline");
    expect(localStorage.getItem("pending-edit:workspace")).toContain("保存する会議");
    expect(changes.dispatchEvent(new Event("canReload",{cancelable:true}))).toBe(false);
    await click(".meeting-preview [role=alert] button");
    expect(localStorage.getItem("pending-edit:workspace")).toBeNull();
    expect(attempts).toBe(2);
    expect(document.querySelector(".meeting-preview .meeting-note")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid title cleanup never deletes a replaced journal or replays a saved title on retry",async()=>{
  const saved=Promise.withResolvers<void>();
  let count=0;
  const view=mainHarness({edit:async()=>{count++;await saved.promise;}});
  const {document,localStorage,window,settle}=view;
  const key="pending-edit:workspace";
  try {
    await settle(10);
    document.querySelector<HTMLButtonElement>(".meeting-row .row")!.click();await settle();
    const title=document.querySelector<HTMLInputElement>(".meeting-title")!;
    for (const value of ["changed","changed again","changed"]) {
      title.value=value;title.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    }
    localStorage.setItem(key,"newer journal");
    saved.resolve();await settle();
    expect(document.querySelector(".meeting-preview [role=alert]")?.textContent).toContain("会議は保存済み");
    document.querySelector<HTMLButtonElement>(".meeting-preview [role=alert] button")!.click();await settle();
    expect(count).toBe(1);
    expect(localStorage.getItem(key)).toBe("newer journal");
  } finally {view.dispose();}
});

function noteEditor(document:Window["document"]) {
  const field=document.querySelector(".notes .dahlia-document")!;
  return (field as typeof field & {editor:import("@tiptap/core").Editor}).editor;
}

test("Solid note editing after failed journal cleanup never replays a saved title over a later rename",async()=>{
  const saved=Promise.withResolvers<void>();
  const writes:Parameters<MainAPI["edit"]>[0][]=[];
  let name="a";
  const view=mainHarness({
    edit:async page=>{writes.push(page);await saved.promise;},
    meeting:async()=>({...detail("a"),meeting:{...detail("a").meeting,title:name}}),
  });
  const {document,localStorage,window,settle,changes}=view;
  const key="pending-edit:workspace";
  try {
    await settle(10);
    document.querySelector<HTMLButtonElement>(".meeting-row .row")!.click();await settle();
    const title=document.querySelector<HTMLInputElement>(".meeting-title")!;
    title.value="保存済み";title.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    localStorage.setItem(key,"replacement");
    saved.resolve();await settle();
    expect(document.querySelector(".meeting-preview [role=alert]")?.textContent).toContain("会議は保存済み");
    expect(changes.dispatchEvent(new Event("canReload",{cancelable:true}))).toBe(false);
    name="更新後";
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"meeting",id:"a"}}));await settle();
    localStorage.removeItem(key);
    expect(noteEditor(document).commands.setContent("<p>追記</p>")).toBe(true);await settle();
    expect(writes).toHaveLength(2);
    expect(writes[1]).toMatchObject({only:"note",note:"追記",title:name});
    expect(localStorage.getItem(key)).toBeNull();
    expect(document.querySelector(".meeting-preview [role=alert]")).toBeNull();
  } finally {view.dispose();}
});

test("Solid notes cancel the first composition without creating a meeting or an undo step",async()=>{
  const writes:string[]=[];
  const view=mainHarness({
    draft:async()=>({...detail("new"),meeting:{...entry("new"),title:"",note:""}}),
    edit:async edit=>{writes.push(edit.note);},
  });
  const {document,window,changes,settle}=view;
  try {
    await settle(10);
    changes.dispatchEvent(new CustomEvent("openMeeting",{detail:{start:false}}));await settle();
    const field=document.querySelector(".notes .dahlia-document")!;
    const editor=noteEditor(document);
    const fire=(name:string)=>field.dispatchEvent(new window.Event(name,{bubbles:true}));
    fire("compositionstart");editor.commands.insertContent("かいぎ");
    editor.commands.clearContent();fire("compositionend");await settle();
    expect(writes).toEqual([]);
    expect(editor.commands.undo()).toBe(false);
    fire("compositionstart");editor.commands.insertContent("ほうもん");
    editor.commands.selectAll();editor.commands.insertContent("訪問");fire("compositionend");await settle();
    expect(writes).toEqual(["訪問"]);
    expect(editor.commands.undo()).toBe(true);await settle();
    expect(editor.getText()).toBe("");
    expect(editor.commands.redo()).toBe(true);await settle();
    expect(editor.getText()).toBe("訪問");
    expect(writes).toEqual(["訪問","","訪問"]);
  } finally {view.dispose();}
});

test("Solid notes journal only confirmed IME text and flush it before leaving the meeting",async()=>{
  const first=Promise.withResolvers<void>();
  const writes:Parameters<MainAPI["edit"]>[0][]=[];
  const view=mainHarness({edit:async page=>{writes.push(page);await first.promise;}});
  const {document,changes,window,localStorage,settle}=view;
  const journal=()=>localStorage.getItem("pending-edit:workspace");
  const click=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!.click();
  try {
    await settle(10);
    click(".meeting-row .row");await settle();
    const field=document.querySelector(".notes .dahlia-document")!;
    const editor=noteEditor(document);
    const fire=(name:string)=>field.dispatchEvent(new window.Event(name,{bubbles:true}));
    const from=editor.state.doc.content.size-1;
    const replace=(text:string)=>{
      editor.commands.setTextSelection({from,to:editor.state.doc.content.size-1});
      if (text) editor.commands.insertContent(text);
      else editor.commands.deleteSelection();
    };
    expect(editor.getText()).toBe("note a");
    fire("compositionstart");replace("ほうもん");
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"meeting",id:"a"}}));await settle();
    expect(editor.getText()).toBe("note aほうもん");
    expect(writes).toHaveLength(0);
    expect(journal()).toBeNull();
    replace("");fire("compositionend");await settle();
    expect(writes).toHaveLength(0);
    fire("compositionstart");replace("ほうもん");replace("訪問");
    expect(journal()).toBeNull();
    fire("compositionend");
    click('.window-navigation [aria-label="戻る"]');await settle();
    expect(field.isConnected).toBe(true);
    expect(writes).toHaveLength(1);
    expect(writes[0]).toMatchObject({id:"a",note:"note a訪問",only:"note"});
    expect(writes[0]!.checkpoint).toBeTruthy();
    expect(JSON.parse(journal()!)).toEqual(writes[0]);
    first.resolve();await settle();
    expect(journal()).toBeNull();
    expect(editor.isDestroyed).toBe(true);
  } finally {first.resolve();view.dispose();}
});

test("Solid notes keep the same editor through tab changes, late saves and workspace refreshes, and release it on navigation",async()=>{
  const first=Promise.withResolvers<void>();
  const writes:Parameters<MainAPI["edit"]>[0][]=[];
  const view=mainHarness({edit:async page=>{writes.push(page);if (writes.length===1) await first.promise;}});
  const {document,changes,settle,window,localStorage}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);
    await click(".meeting-row .row");
    const field=document.querySelector(".notes .dahlia-document")!;
    expect(document.querySelector(".notes [role=alert]")?.textContent).toBeUndefined();
    const editor=noteEditor(document);
    field.dispatchEvent(new window.Event("compositionstart",{bubbles:true}));
    await click('.window-navigation [aria-label="戻る"]');
    expect(field.isConnected).toBe(true);
    field.dispatchEvent(new window.Event("compositionend",{bubbles:true}));
    expect(editor.isEditable).toBe(true);
    expect(editor.commands.setContent("<h2>訪問</h2>")).toBe(true);
    await settle();
    expect(writes).toHaveLength(1);
    expect(writes[0]).toMatchObject({only:"note",note:"訪問",id:"a"});
    expect(writes[0]!.checkpoint).toBeTruthy();
    expect(editor.commands.insertContent("先")).toBe(true);
    await settle();
    const title=document.querySelector<HTMLInputElement>(".meeting-title")!;
    title.value="最新";title.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"meeting",id:"a"}}));await settle();
    expect(document.querySelector(".notes h2")?.textContent).toBe("訪問先");
    expect(title.value).toBe("最新");
    const journal=JSON.parse(localStorage.getItem("pending-edit:workspace")!);
    expect(journal).toMatchObject({note:"訪問先",title:"最新"});
    expect(journal.checkpoint).not.toBe(writes[0]!.checkpoint);
    expect(writes).toHaveLength(1);
    await click('[aria-keyshortcuts="Meta+5"]');
    await click('[aria-keyshortcuts="Meta+2"]');
    expect(document.querySelector(".notes .dahlia-document")===field).toBe(true);
    first.resolve();await settle();
    expect(writes).toHaveLength(2);
    expect(writes[1]).toMatchObject(journal);
    expect(writes[1]!.only).toBeUndefined();
    expect(localStorage.getItem("pending-edit:workspace")).toBeNull();
    await click('.window-navigation [aria-label="戻る"]');
    expect(editor.isDestroyed).toBe(true);
  } finally {view.dispose();}
});

test("Solid notes protect mismatched checkpoints, retry against current data and preserve a failed note for startup recovery",async()=>{
  let page:ReturnType<typeof detail>["meeting"] & {checkpoint?:string}={...detail("a").meeting,checkpoint:"not-base64"};
  const writes:Parameters<MainAPI["edit"]>[0][]=[];
  const view=mainHarness({
    meeting:async()=>({...detail("a"),meeting:page}),
    edit:async edit=>{writes.push(edit);throw Error("offline");},
  });
  const {document,changes,localStorage,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const refresh=async()=>{changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"meeting",id:"a"}}));await settle();};
  try {
    await settle(10);
    await click(".meeting-row .row");
    expect(document.querySelector(".notes pre")?.textContent).toBe("note a");
    expect(document.querySelector(".notes .dahlia-document")).toBeNull();
    expect(document.querySelector<HTMLButtonElement>('.notes [aria-label="太字"]')?.disabled).toBe(true);
    expect(writes).toHaveLength(0);
    page={...page,checkpoint:""};await refresh();
    await click(".notes [role=alert] + button");
    expect(document.querySelector(".notes [role=alert]")?.textContent).toContain("メモの保存形式を確認");
    page=detail("a").meeting;await refresh();
    await click(".notes [role=alert] + button");
    const editor=noteEditor(document);
    const field=editor.view.dom;
    expect(editor.commands.setContent("<h2>復元する見出し</h2>")).toBe(true);
    await settle();
    expect(document.querySelector(".meeting-preview [role=alert]")?.textContent).toContain("offline");
    await click('.window-navigation [aria-label="戻る"]');
    expect(field.isConnected).toBe(true);
    expect(changes.dispatchEvent(new Event("canReload",{cancelable:true}))).toBe(false);
    const raw=localStorage.getItem("pending-edit:workspace")!;
    expect(JSON.parse(raw)).toMatchObject({only:"note",note:"復元する見出し",checkpoint:writes[0]!.checkpoint});
    const recovered:unknown[]=[];
    const reopened=mainHarness({},raw,async input=>{recovered.push(input);});
    try {
      await reopened.settle(10);
      expect(recovered).toEqual([{workspace:"workspace",page:JSON.parse(raw)}]);
      expect(reopened.localStorage.getItem("pending-edit:workspace")).toBeNull();
    } finally {reopened.dispose();}
    const mismatch=mainHarness({meeting:async()=>({...detail("a"),meeting:{...page,checkpoint:writes[0]!.checkpoint!}})});
    try {
      await mismatch.settle(10);
      mismatch.document.querySelector<HTMLButtonElement>(".meeting-row .row")!.click();await mismatch.settle();
      expect(mismatch.document.querySelector(".notes [role=alert]")?.textContent).toContain("メモの本文が一致しません");
      expect(mismatch.document.querySelector(".notes pre")?.textContent).toBe("note a");
    } finally {mismatch.dispose();}
  } finally {view.dispose();}
});

test("Solid recording binds the menu setup to the new draft, survives navigation and stops the active session once",async()=>{
  const starts:Parameters<MainAPI["record"]>[0][]=[],stops:string[]=[];
  const setup=recordingSetup(defaultRecording);
  const delayed=Promise.withResolvers<void>();
  let running=false;
  const view=mainHarness({
    record:async input=>{starts.push(input);running=true;},
    stop:async({recording})=>{stops.push(recording);await delayed.promise;running=false;},
    activity:async()=>({summaries:[],titles:{draft:"録音先"},job:running ? {meeting:"draft",recording:"session",source:"both",phase:"recording"} : undefined}),
    inputLevels:async()=>({mic:27,system:68}),
  });
  const {document,window,changes,settle}=view;
  const button=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!;
  try {
    await settle(10);
    changes.dispatchEvent(new CustomEvent("openMeeting",{detail:{start:setup}}));await settle();
    expect(starts).toEqual([{id:"draft",expected:setup}]);
    expect(button(".dock-meeting").textContent).toContain("録音先");
    expect(document.querySelector('[data-source=mic]')?.getAttribute("aria-valuenow")).toBe("27");
    expect(button(".quick-record").disabled).toBe(true);
    button(".meeting-row .row").click();await settle();
    expect(button(".record-elsewhere")).toBeTruthy();
    button('.window-navigation [aria-label="サイドバーを閉じる"]').click();await settle();
    button('.audio-dock[data-floating=true] .dock-meeting').click();await settle();
    expect(document.querySelector<HTMLInputElement>(".meeting-title")?.value).toBe("draft");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"r",metaKey:true,shiftKey:true}));
    button(".meeting-preview .stop").click();await settle();
    expect(stops).toEqual(["session"]);
    expect(changes.dispatchEvent(new Event("canReload",{cancelable:true}))).toBe(false);
    delayed.resolve();await settle();
    expect(document.querySelector(".recording-dock")).toBeNull();
    expect(button(".meeting-preview .record").disabled).toBe(false);
  } finally {view.dispose();}
});

test("Solid quick record drops a superseded draft and never starts after a failed note save",async()=>{
  const draft=Promise.withResolvers<ReturnType<typeof detail>>();
  const starts:string[]=[];
  const view=mainHarness({draft:()=>draft.promise,record:async({id})=>{starts.push(id);},edit:async()=>{throw Error("disk full");}});
  const {document,settle,window}=view;
  const button=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!;
  try {
    await settle(10);
    button(".quick-record").click();await settle();
    button(".meeting-row .row").click();await settle();
    draft.resolve(detail("stale"));await settle();
    expect(starts).toEqual([]);
    const title=document.querySelector<HTMLInputElement>(".meeting-title")!;
    title.value="編集";title.dispatchEvent(new window.Event("input",{bubbles:true}));
    button(".meeting-preview .record").click();await settle();
    const notice=document.querySelector(".meeting-preview [role=alert]")!;
    expect(notice.textContent).toContain("disk full");
    expect(Array.from(notice.querySelectorAll("button"),button=>button.textContent)).toEqual(["再試行"]);
    expect(document.querySelector("main > [role=alert]")?.textContent ?? "").not.toContain("アクセス権を確認");
    expect(starts).toEqual([]);
  } finally {view.dispose();}
});

test("Solid recording isolates captions, recovery and meter polling from library reads and ignores hidden previews",async()=>{
  const calls:unknown[]=[],resumes:unknown[]=[];
  const first=Promise.withResolvers<{mic:number}>();
  let meters=0,hidden=false;
  const view=mainHarness({
    activity:async()=>({summaries:[],titles:{},job:{meeting:"a",recording:"r",phase:"recording",source:"mic",live:"mic",
      recovery:{source:"system",id:"interrupted",pending:false},started:1,captionLocale:"auto",resumeCaptionLocale:"auto",
      captionControl:{revision:"expected",pending:false,locales:["auto","ja-JP","en-US"]}}}),
    meeting:async({id})=>({...detail(id),recordings:[{id:"r",created:1,audio:false,interrupted:false,revisions:[]}]}),
    captions:async()=>({mic:"未確定です",system:"表示しない",translationUnavailable:true}),
    inputLevels:async()=>++meters===1 ? first.promise : {mic:92},
    changeCaptions:async input=>{calls.push(input);},resumeInput:async input=>{resumes.push(input);},
  });
  const {document,window,settle,reads}=view;
  const button=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!;
  function visibility(value:boolean) {hidden=value;document.dispatchEvent(new window.Event("visibilitychange"));}
  try {
    Object.defineProperty(document,"hidden",{get:()=>hidden});
    await settle(10);
    button(".meeting-row .row").click();await settle();
    button('[aria-keyshortcuts="Meta+4"]').click();await settle();
    expect(document.querySelector(".live-captions")?.textContent).toContain("未確定です");
    expect(document.querySelector(".live-captions")?.textContent).toContain("翻訳を利用できません");
    expect(document.querySelector("[name=liveCaptions] option[value=auto]")?.textContent).toBe("自動判定");
    expect(!!document.querySelector(".confirmed-speech")).toBe(true);
    expect(document.querySelector(".live-captions")?.textContent).not.toContain("表示しない");
    expect(document.querySelector(".line")).toBeNull();
    button(".input-recovery button").click();await settle();
    expect(resumes).toEqual([{recording:"r",interruption:"interrupted"}]);
    document.querySelector<HTMLInputElement>('[name=liveCaptionEnabled]')!.click();await settle();
    expect(calls).toEqual([{recording:"r",expected:"expected",locale:null,resumeOnly:false}]);
    expect(reads).toHaveLength(1);
    visibility(true);visibility(false);visibility(true);first.resolve({mic:6});await settle(130);
    expect(meters).toBe(1);
    expect(document.querySelector("[role=meter]")?.getAttribute("aria-valuenow")).toBe("0");
    visibility(false);await settle();
    expect(document.querySelector("[role=meter]")?.getAttribute("aria-valuenow")).toBe("92");
    const resumed=reads.length;
    await settle(125);
    expect(meters).toBeGreaterThan(2);
    expect(reads).toHaveLength(resumed);
  } finally {view.dispose();}
  const count=meters;
  await Bun.sleep(120);
  expect(meters).toBe(count);
});

test("Solid search opens the matching transcript session, protects partial lines and goes back to the beginning",async()=>{
  const reads:unknown[]=[],queries:unknown[]=[];
  const view=mainHarness({
    readLibraryPage:async()=>({version:1,snapshot:{items:[{...entry("a"),matched:"transcript",matchText:"決定",excerpt:"会議の決定"},
      {...entry("b"),matched:"summary",matchText:"決定"}],more:false}}),
    meeting:async({id})=>({...detail(id),documents:{summary:"v1",canvas:null},recordings:["one","two"].map((key,index)=>({
      id:key,created:index+1,audio:true,interrupted:false,revisions:[{id:key+"-v",created:1,number:1}],
    }))}),
    document:async()=>({current:"v1",currentVersion:"v1",body:"# 決定",history:[{id:"v1",created:1,origin:"編集"}]}),
    locateLine:async input=>{queries.push(input);return {recording:"one",revision:"one-v",ordinal:142,offset:200};},
    lines:async input=>{
      reads.push(input);
      return {lines:[{source:"mic",text:input.cursor?.ordinal ? "決定" : "最初",startMs:1,endMs:2}]};
    },
  });
  const {document,settle}=view;
  try {
    await settle(10);
    const rows=()=>document.querySelectorAll<HTMLButtonElement>(".meeting-row button.row");
    rows()[0]!.click();await settle();
    expect(queries).toEqual([{id:"a",query:"決定"}]);
    expect(reads).toEqual([{id:"a",revision:"one-v",cursor:{ordinal:142,offset:120}}]);
    expect(document.querySelector(".line[data-match=true] p")?.textContent).toBe("決定");
    expect(document.querySelector(".line p[tabindex]")).toBeNull();
    document.querySelector<HTMLButtonElement>(".paging button")!.click();await settle();
    expect(document.querySelector(".line p[tabindex]")?.textContent).toBe("最初");
    expect(document.querySelector(".line[data-match=true]")).toBeNull();
    rows()[1]!.click();await settle();
    expect(document.querySelector(".summary h1")?.textContent).toBe("決定");
    expect(queries).toHaveLength(1);
  } finally {view.dispose();}
});

test("Solid meeting export waits for pending edits, retries errors and keeps a cancelled chooser open",async()=>{
  const pending=Promise.withResolvers<void>();
  const saves:unknown[]=[],copies:unknown[]=[];
  const view=mainHarness({
    edit:async()=>pending.promise,
    saveExport:async input=>{saves.push(input);if (saves.length===1) throw Error("disk full");return false;},
    copy:async input=>{copies.push(input);},
  });
  const {window,document,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const dialog=".meeting-export[open]",save=dialog+" button:last-child";
  try {
    await settle(10);await click(".meeting-row .row");
    const title=document.querySelector<HTMLInputElement>(".meeting-title")!;
    title.value="保留中";title.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    await click('button[aria-label="会議を書き出す"]');
    expect(document.querySelectorAll(dialog+" option:disabled")).toHaveLength(2);
    await click(save);
    expect(saves).toBeEmpty();
    pending.resolve();await settle();
    expect(document.querySelector(dialog+" [role=alert]")?.textContent).toContain("disk full");
    await click(save);
    expect(document.querySelector(dialog)).toBeTruthy();
    expect(saves).toEqual(Array(2).fill({id:"a",format:"markdown"}));
    await click(dialog+" button:nth-child(2)");
    expect(copies).toEqual([{id:"a",format:"markdown"}]);
    expect(document.querySelector(dialog)).toBeNull();
  } finally {pending.resolve();view.dispose();}
});

test("Solid transcript retry opens with the Electrobun request proxy and reuses the failed attempt",async()=>{
  const requests:unknown[]=[];
  const view=mainHarness({
    // Electrobun synthesizes a request for any unknown property, including then.
    ...{then:()=>{}},
    meeting:async({id})=>({...detail(id),recordings:[{id:"r",created:1,audio:true,interrupted:false,revisions:[],
      failure:{status:"failed",attempt:"failed-run",locale:"ja-JP",languageDetection:"off",stallMinutes:2}}]}),
    speechCatalog:async()=>({verified:true,locales:["en-US"],detectable:[],choices:["en-US"]}),
    transcribe:async input=>{requests.push(input);},
  });
  const {document,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+4"]');
    await click(".transcript-actions button");
    expect(document.querySelector<HTMLSelectElement>(".transcribe-dialog[open] select")?.value).toBe("previous");
    await click(".transcribe-dialog button:last-child");
    expect(requests).toEqual([{id:"a",recording:"r",retryAttempt:"failed-run",summarize:false}]);
  } finally {view.dispose();}
});

test("Solid transcript isolates versions, retries a failed page, restores the selection and transcribes only on request",async()=>{
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["lines"]>>>();
  const old={id:"old",created:10,number:1,live:1},latest={id:"new",created:20,number:2};
  const recording={id:"second",created:2,audio:true,interrupted:false,revisions:[latest,old]};
  const restores:unknown[]=[],transcribes:unknown[]=[],starts:unknown[]=[];
  let attempts=0;
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),recordings:[{...recording,id:"first",created:1,revisions:[{...old,id:"legacy"}]},recording]}),
    record:async input=>{starts.push(input);},
    lines:async({revision,cursor})=>{
      if (revision==="new" && !restores.length) return late.promise;
      if (cursor?.offset===80 && ++attempts===1) throw Error("retry page");
      return {lines:[{source:revision==="legacy" ? null : "mic",text:revision+cursor?.offset,startMs:1000,endMs:2000}],
        next:cursor?.offset ? undefined : {ordinal:1,offset:80}};
    },
    restoreTranscript:async input=>{restores.push(input);},
    transcribe:async input=>{transcribes.push(input);},
    speechCatalog:async()=>({verified:true,locales:["en-US"],detectable:[],choices:["en-US"]}),
  });
  const {window,document,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const choose=async(selector:string,value:string)=>{
    const select=document.querySelector<HTMLSelectElement>(selector)!;
    select.value=value;select.dispatchEvent(new window.Event("change",{bubbles:true}));await settle();
  };
  try {
    await settle(10);await click(".meeting-row .row");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"r",metaKey:true,shiftKey:true}));await settle();
    expect(starts).toEqual([{id:"a",expected:undefined}]);
    await click('[aria-keyshortcuts="Meta+4"]');
    await choose('[aria-label="文字起こしの版"]',"old");
    late.resolve({lines:[{source:"mic",text:"stale",startMs:0,endMs:1}]});await settle();
    expect(document.querySelector(".line p")?.textContent).toBe("old0");
    await click(".paging button:last-child");
    expect(document.querySelector(".meeting-preview [role=alert]")?.textContent).toContain("retry page");
    await click(".meeting-preview [role=alert] button");
    expect(document.querySelector(".line p")?.textContent).toBe("old80");
    await click(".paging button:first-child");
    expect(document.querySelector(".line p")?.textContent).toBe("old0");
    await click(".transcript-actions button");
    expect(restores).toEqual([{id:"a",recording:"second",revision:"old"}]);
    expect(document.querySelector(".line p")?.textContent).toBe("new0");
    await choose('[aria-label="開始日時を選択"]',"first");
    expect(document.querySelector(".legacy")?.textContent).toBe("legacy0");
    await click(".transcript-actions button");
    await click(".transcribe-dialog button[type=button]");
    expect(transcribes).toHaveLength(0);
    await click(".transcript-actions button");
    await choose(".transcribe-dialog select","en-US");
    await click(".transcribe-dialog button:last-child");
    expect(transcribes).toEqual([{id:"a",recording:"first",locale:"en-US",summarize:false}]);
  } finally {view.dispose();}
});

test("Solid transcript corrects complete utterances only and preserves the draft if the revision changed",async()=>{
  const saved:unknown[]=[];
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),recordings:[{id:"run",audio:true,created:1,interrupted:false,
      revisions:[{id:"version",number:1,created:1}]}]}),
    lines:async()=>({lines:["一つ","二つ","分割"].map(text=>({source:"system",text,startMs:0,endMs:1000})),next:{ordinal:2,offset:4096}}),
    correctLine:async input=>{saved.push(input);if (saved.length===1) throw Error("現在の版の発話を選択してください。");},
  });
  const {document,window,changes,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+4"]');
    const lines=document.querySelectorAll(".line p");
    lines[2]!.dispatchEvent(new window.MouseEvent("dblclick",{bubbles:true}));await settle();
    expect(document.querySelector("dialog[open]")).toBeNull();
    lines[1]!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"F2",bubbles:true}));await settle();
    const field=document.querySelector<HTMLTextAreaElement>("dialog[open] textarea")!;
    expect(field.value).toBe("二つ");
    field.value="二つ目";
    expect(changes.dispatchEvent(new Event("canReload",{cancelable:true}))).toBe(false);
    await click("dialog[open] button:last-child");
    expect(document.querySelector("dialog [role=alert]")?.textContent).toContain("現在の版");
    expect(field.value).toBe("二つ目");
    expect(saved).toEqual([{id:"a",recording:"run",revision:"version",ordinal:1,text:"二つ目"}]);
    await click("dialog[open] button[type=button]");
    expect(document.querySelector("dialog[open]")).toBeNull();
    lines[0]!.dispatchEvent(new window.MouseEvent("dblclick",{bubbles:true}));await settle();
    await click("dialog[open] button:last-child");
    expect(saved).toHaveLength(2);
    expect(document.querySelector("dialog[open]")).toBeNull();
  } finally {view.dispose();}
});

test("Solid recording dock shows only the committed meeting title after navigation",async()=>{
  const saved=Promise.withResolvers<void>();
  let title="before";
  const view=mainHarness({
    activity:async()=>({summaries:[],titles:{a:title},job:{recording:"r",meeting:"a",phase:"recording"}}),
    edit:async page=>{await saved.promise;title=page.title;},
  });
  const {document,window,settle}=view;
  const dock=()=>document.querySelector(".dock-meeting .truncate")?.textContent;
  try {
    await settle(10);
    const rows=document.querySelectorAll<HTMLButtonElement>(".meeting-row .row");
    rows[0]!.click();await settle();
    const field=document.querySelector<HTMLInputElement>(".meeting-title")!;
    field.value="after";field.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    expect(dock()).toBe("before");
    saved.resolve();await settle();
    rows[1]!.click();await settle();
    expect(dock()).toBe("after");
  } finally {saved.resolve();view.dispose();}
});

test("Solid live Canvas confirms sharing and can stop queued and active work independently",async()=>{
  const calls:unknown[]=[];
  let enabled=false,running=true;
  const view=mainHarness({
    activity:async()=>({summaries:[],titles:{a:"meeting"},job:running ? {recording:"r",meeting:"a",phase:"recording",
      canvasThread:enabled ? "thread" : undefined} : undefined}),
    meeting:async({id})=>({...detail(id),canvasRecording:enabled ? "r" : undefined,canvasRunning:true}),
    liveCanvas:async request=>{calls.push(request);enabled=request.enabled;},
    interruptCanvas:async request=>{calls.push(request);},
  });
  const {document,changes,settle}=view;
  const toggle=()=>document.querySelector<HTMLInputElement>('[name="liveCanvas"]')!;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const refresh=async(kind:string)=>{changes.dispatchEvent(new CustomEvent("changed",{detail:{kind,id:"a"}}));await settle();};
  try {
    await settle(10);
    expect(toggle().disabled).toBe(false);
    toggle().click();await settle();
    await click(".canvas-confirm button:last-child");
    expect(calls).toEqual([]);
    toggle().click();await settle();
    await click(".canvas-confirm button");
    expect(calls).toEqual([{recording:"r",enabled:true}]);
    await refresh("recordingStatus");
    expect(toggle().checked).toBe(true);
    toggle().click();await refresh("canvas");
    expect(toggle().checked).toBe(false);
    expect(calls.at(-1)).toEqual({recording:"r",enabled:false});
    enabled=true;running=false;await refresh("recordings");
    await click(".meeting-row .row");
    await click(".canvas-delivery button:first-child");
    await click(".canvas-delivery button:last-child");
    expect(calls.slice(2)).toEqual([{recording:"r",enabled:false},{id:"a"}]);
  } finally {view.dispose();}
});

test("Solid live inputs hold the acknowledged device, protect the last source and use the current revision",async()=>{
  const writes:Parameters<MainAPI["changeInput"]>[0][]=[];
  const pending=Promise.withResolvers<void>();
  let both=false;
  const view=mainHarness({
    activity:async()=>({summaries:[],titles:{},job:{recording:"r",meeting:"a",phase:"recording",source:both ? "both" : "mic",
      inputs:{revision:both ? "two" : "one",microphone:"absent"}}}),
    microphones:async()=>[{id:"connected",name:"External"}],
    changeInput:async input=>{writes.push(input);if (writes.length===1) await pending.promise;else throw Error("stale");},
  });
  const {document,window,changes,settle}=view;
  try {
    await settle(10);
    const mic=document.querySelector<HTMLSelectElement>("[name=liveMicrophone]")!;
    const system=document.querySelector<HTMLInputElement>("[name=liveSystem]")!;
    expect(mic.value).toBe("device:absent");
    expect(mic.options[0]!.disabled).toBe(true);
    expect(mic.selectedOptions[0]?.disabled).toBe(true);
    system.click();await settle();
    expect(system.checked).toBe(false);
    expect(mic.disabled).toBe(true);
    both=true;pending.resolve();
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"recordingStatus",id:"a"}}));await settle();
    expect(system.checked).toBe(true);
    expect(mic.options[0]!.disabled).toBe(false);
    mic.value="device:connected";mic.dispatchEvent(new window.Event("change",{bubbles:true}));await settle();
    expect(writes).toEqual([{recording:"r",expected:"one",source:"system",enabled:true},
      {recording:"r",expected:"two",source:"mic",enabled:true,microphone:"connected"}]);
    expect(document.querySelector(".recording-dock [role=alert]")?.textContent).toContain("stale");
    expect(mic.value).toBe("device:absent");
  } finally {view.dispose();}
});

test("meeting chat shortcuts record and capture the displayed meeting without leaving chat",async()=>{
  const calls:string[]=[];
  const pending=Promise.withResolvers<void>();
  let delay=false;
  const view=mainHarness({
    mainChat:async location=>{
      if (delay) await pending.promise;
      return {workspace:"workspace",location,configured:true,detached:false,meeting:"Visit"};
    },
    capture:async({id})=>{calls.push("capture "+id);},
    record:async({id})=>{calls.push("record "+id);},
  });
  const {document,window,settle,changes}=view;
  try {
    await settle(10);
    changes.dispatchEvent(new CustomEvent("showMain",{detail:{view:"chat",location:{id:"a",thread:"b"}}}));await settle();
    for (const key of ["s","r"]) {
      window.dispatchEvent(new window.KeyboardEvent("keydown",{key,metaKey:true,shiftKey:true}));await settle();
    }
    expect(calls).toEqual(["capture a","record a"]);
    expect(!!document.querySelector(".main-chat textarea")).toBe(true);
    delay=true;
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"s",metaKey:true,shiftKey:true}));
    document.querySelector<HTMLButtonElement>('.window-navigation [aria-label="ダッシュボード"]')!.click();
    await settle();pending.resolve();await settle();
    expect(calls).toEqual(["capture a","record a"]);
  } finally {view.dispose();}
});

test("Solid manual capture keeps the intended draft during navigation and routes the shortcut to a background recording",async()=>{
  const calls:string[]=[];
  const pending=Promise.withResolvers<void>();
  let recording=false;
  const view=mainHarness({
    capture:async({id})=>{calls.push(id);if (calls.length===1) await pending.promise;else throw Error("cancelled");},
    activity:async()=>({summaries:[],titles:{b:"背景"},job:recording ? {recording:"r",meeting:"b",phase:"recording"} : undefined}),
  });
  const {document,window,changes,settle}=view;
  const button=(selector:string)=>document.querySelector<HTMLButtonElement>(selector)!;
  const shortcut=()=>window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"s",metaKey:true,shiftKey:true}));
  try {
    await settle(10);
    button("aside .new").click();await settle();
    button("#capture").click();shortcut();await settle();
    expect(calls).toEqual(["draft"]);
    expect(changes.dispatchEvent(new Event("canReload",{cancelable:true}))).toBe(false);
    button(".meeting-row .row").click();await settle();
    pending.resolve();await settle();
    expect(document.querySelector<HTMLInputElement>(".meeting-title")?.value).toBe("a");
    button('[aria-keyshortcuts="Meta+4"]').click();await settle();
    expect(document.querySelector(".empty kbd")?.textContent).toContain("⇧⌘R");
    recording=true;changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"recordingStatus",id:"b"}}));await settle();
    expect(document.querySelector(".empty kbd")).toBeNull();
    expect(button("#capture").hasAttribute("aria-keyshortcuts")).toBe(false);
    shortcut();await settle();
    expect(document.querySelector("main > [role=alert]")?.textContent).toContain("cancelled");
    button("#capture").click();await settle();
    expect(calls).toEqual(["draft","b","a"]);
  } finally {view.dispose();}
});

test("Solid image selection invalidates changed confirmations, preserves failed selections and locks during recording",async()=>{
  const writes:unknown[]=[];
  let version=2,recording=false;
  const view=mainHarness({
    activity:async()=>({summaries:[],titles:{},job:recording ? {phase:"recording",meeting:"a",recording:"run"} : undefined}),
    meeting:async({id})=>({...detail(id),shots:["a1","a2","a3"].map(id=>({id,created:1,version,crop:null,recording:null,offsetMs:null,recognized:true}))}),
    deleteShots:async input=>{writes.push(input);throw Error("disk full");},
  });
  const {document,changes,settle,window}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const toggle=".gallery-controls > button:last-child",remove=".gallery-delete > button",modal=".gallery-delete dialog[open]";
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+3"]');
    await click(toggle);await click(".shot-pick");
    document.querySelectorAll(".shot-pick")[1]!.dispatchEvent(new window.MouseEvent("click",{bubbles:true,shiftKey:true}));
    await settle();
    expect(document.querySelectorAll(".shot-pick[aria-pressed=true]")).toHaveLength(2);
    await click(remove);
    expect(document.querySelector(modal)?.textContent).toContain("2 枚");
    version++;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();
    expect(document.querySelector(modal)).toBeNull();
    expect(writes).toHaveLength(0);
    await click(remove);await click(modal+" button:last-child");
    expect(writes).toEqual([{id:"a",shots:[{id:"a1",version},{id:"a2",version}]}]);
    expect(document.querySelector(".gallery-toolbar [role=alert]")?.textContent).toContain("disk full");
    expect(document.querySelectorAll(".shot-pick[aria-pressed=true]")).toHaveLength(2);
    await click(remove);
    recording=true;changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"recordingStatus",id:"a"}}));await settle();
    expect(document.querySelector(modal)).toBeNull();
    expect(document.querySelector(".shot-pick")).toBeNull();
    expect(document.querySelector<HTMLButtonElement>(toggle)?.disabled).toBe(true);
    expect(writes).toHaveLength(1);
  } finally {view.dispose();}
});

test("Solid thumbnail actions target the visible revision, dismiss on change and respect summary exclusion",async()=>{
  const copies:string[]=[],exports:unknown[]=[],edits:unknown[]=[];
  let version=1;
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),shots:[{id:"one",created:1,version,crop:null,hidden:version>1,recording:null,offsetMs:null,recognized:true}]}),
    image:async()=>"blob:fixture",
    copySummary:async({markdown})=>{copies.push(markdown);},
    exportImage:async input=>{exports.push(input);return input.copy;},
    editImage:async input=>{edits.push(input);throw Error("OCR failed");},
  });
  const {document,window,settle,changes}=view;
  Object.assign(window,{IntersectionObserver:class {
    constructor(private notify:(entries:{isIntersecting:boolean}[])=>void) {}
    observe(){queueMicrotask(()=>this.notify([{isIntersecting:true}]));}
    disconnect(){}
  }});
  Object.assign(window.HTMLElement.prototype,{showPopover(){},hidePopover(){}});
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const open=async()=>{
    const event=new window.MouseEvent("contextmenu",{bubbles:true,cancelable:true});
    document.querySelector(".shot img")!.dispatchEvent(event);await settle();
    expect(event.defaultPrevented).toBe(true);
  };
  const menu=".shot-menu [role=menuitem]";
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+3"]');
    await open();
    expect(document.querySelectorAll(menu)).toHaveLength(5);
    await click(menu+'[aria-label="要約用の Markdown をコピー"]');
    expect(copies).toEqual(["![スクリーンショット](dahlia://images/one)"]);
    await open();await click(menu+'[aria-label="画像をコピー"]');
    expect(exports).toEqual([{id:"a",shot:"one",version:1,copy:true}]);
    await open();version++;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();
    expect(document.querySelector(menu)).toBeNull();
    await open();
    expect(document.querySelector(".shot-menu")?.textContent).not.toContain("Markdown");
    await click(menu+'[aria-label="画像を保存"]');
    expect(exports.at(-1)).toEqual({id:"a",shot:"one",version:2,copy:false});
    expect(document.querySelector(".picture [role=status]")).toBeNull();
    await open();await click(menu+'[aria-label="文字を再認識"]');
    expect(edits).toEqual([{id:"a",shot:"one",version:2,crop:null}]);
    expect(document.querySelector(".picture [role=alert]")?.textContent).toContain("OCR failed");
    await click(".gallery-controls > button:last-child");await open();
    expect(document.querySelector(menu)).toBeNull();
  } finally {view.dispose();}
});

test("Solid image crop retains a failed edit and never overwrites a newer image",async()=>{
  const writes:unknown[]=[],reads:unknown[]=[];
  let version=1;
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),shots:[{id:"one",created:1,version,crop:null,recording:null,offsetMs:null,recognized:true}]}),
    image:async input=>{reads.push(input);return "blob:fixture";},
    editImage:async input=>{writes.push(input);throw Error("disk full");},
  });
  const {document,window,settle,changes}=view;
  Object.assign(window,{IntersectionObserver:class {
    constructor(private notify:(entries:{isIntersecting:boolean}[])=>void) {}
    observe(){queueMicrotask(()=>this.notify([{isIntersecting:true}]));}
    disconnect(){}
  }});
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+3"]');
    await click(".shot-tools button");
    expect(reads.at(-1)).toEqual({id:"a",shot:"one",version:1,original:true});
    const image=document.querySelector(".crop-dialog img")!;
    Object.defineProperties(image,{naturalWidth:{value:200},naturalHeight:{value:100}});
    image.dispatchEvent(new window.Event("load"));await settle();
    document.querySelector('[data-handle="top-left"]')!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"ArrowRight",shiftKey:true,bubbles:true}));
    await settle();
    const save=".crop-footer button:last-child";
    await click(save);
    expect(writes).toEqual([{id:"a",shot:"one",version:1,crop:{left:0.05,top:0,right:1,bottom:1}}]);
    expect(document.querySelector(".crop-dialog [role=alert]")?.textContent).toContain("disk full");
    expect(document.querySelector(".crop-dialog output")?.textContent).toContain("190 × 100");
    version++;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();
    expect(document.querySelector(".crop-dialog [role=alert]")?.textContent).toContain("画像が変更");
    expect(document.querySelector<HTMLButtonElement>(save)?.disabled).toBe(true);
    await click(".crop-footer button:first-of-type");
    expect(document.querySelector(".crop-dialog")).toBeNull();
    expect(writes).toHaveLength(1);
  } finally {view.dispose();}
});

test("Solid shots retain an unsaved caption after a write failure, reject stale edits and lock trash",async()=>{
  const writes:unknown[]=[];
  let caption="元の説明",trashed=false;
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),metadata:{favorite:false,trashed,participants:"",projectId:null},
      shots:[{id:"shot",created:1,version:2,crop:null,recording:null,offsetMs:null,recognized:true,caption}]}),
    annotate:async input=>{writes.push(input);throw Error("disk full");},
  });
  const {document,changes,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const refresh=async()=>{changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();};
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+3"]');
    await click(".shot-caption");
    const field=document.querySelector<HTMLTextAreaElement>(".shot-description textarea")!;
    expect(field.value).toBe(caption);
    field.value="編集後";
    await click(".shot-description input");await click(".shot-description button:last-child");
    expect(writes).toEqual([{id:"a",shot:"shot",caption:"編集後",hidden:true}]);
    expect(document.querySelector(".shot-description [role=alert]")?.textContent).toContain("disk full");
    caption="別の編集";await refresh();
    expect(field.value).toBe("編集後");
    await click(".shot-description button:last-child");
    expect(writes).toHaveLength(1);
    expect(document.querySelector(".shot-description [role=alert]")?.textContent).toContain("画像が変更");
    await click(".shot-description button[type=button]");
    trashed=true;await refresh();
    expect(document.querySelector<HTMLButtonElement>(".shot-caption")?.disabled).toBe(true);
    expect(document.querySelector("#capture")).toBeNull();
  } finally {view.dispose();}
});

test("Solid image analysis requires fresh confirmation for a replaced job and only controls the active token",async()=>{
  let token="first";
  const events:Parameters<MainAPI["controlImageJob"]>[0][]=[];
  const view=mainHarness({
    meeting:async({id})=>({...detail(id),shots:[{id:"shot",created:1,version:2,crop:null,recording:null,offsetMs:null,recognized:true,
      processing:{stage:"model",status:"failed",automatic:true,attempts:1,token}}]}),
    controlImageJob:async input=>{events.push(input);},
  });
  const {document,changes,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  const retry=".image-status > button:first-of-type";
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+3"]');
    await click(retry);
    expect(document.querySelector(".image-status dialog[open]")?.textContent).toContain("画像を再送");
    token="replacement";
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"content",id:"a"}}));await settle();
    expect(document.querySelector(".image-status dialog[open]")).toBeNull();
    await click(retry);await click(".image-status dialog[open] button:first-child");
    expect(events).toHaveLength(0);
    await click(retry);await click(".image-status dialog[open] button:last-child");
    await click('.image-status [aria-label="この画像の処理を中止"]');
    const target={id:"a",shot:"shot",version:2,token:"replacement"};
    expect(events).toEqual([{...target,action:"retry"},{...target,action:"stop"}]);
  } finally {view.dispose();}
});

test("Solid main defers reload while recording but keeps meeting navigation available",async()=>{
  let recording=true;
  const view=mainHarness({activity:async()=>({summaries:[],titles:{},job:recording ? {meeting:"b",recording:"run",phase:"recording"} : undefined})});
  const {document,changes,settle}=view;
  const reload=()=>changes.dispatchEvent(new Event("canReload",{cancelable:true}));
  try {
    await settle(10);
    expect(reload()).toBe(false);
    document.querySelector<HTMLButtonElement>(".meeting-row .row")!.click();await settle();
    expect(document.querySelector(".notes .dahlia-document")).toBeTruthy();
    expect(reload()).toBe(false);
    recording=false;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"recordingStatus",id:"b"}}));await settle();
    expect(reload()).toBe(true);
  } finally {view.dispose();}
});

test("Solid notes allow navigation if the matching journal was already cleared before SQLite acknowledged the save",async()=>{
  const saved=Promise.withResolvers<void>();
  const view=mainHarness({edit:async()=>saved.promise});
  const {document,settle,localStorage}=view;
  try {
    await settle(10);
    document.querySelector<HTMLButtonElement>(".meeting-row .row")!.click();await settle();
    const editor=noteEditor(document);
    editor.commands.insertContent("保存");await settle();
    expect(localStorage.getItem("pending-edit:workspace")).toContain("保存");
    localStorage.removeItem("pending-edit:workspace");
    document.querySelector<HTMLButtonElement>('.window-navigation [aria-label="戻る"]')!.click();await settle();
    expect(editor.isDestroyed).toBe(false);
    saved.resolve();await settle();
    expect(editor.isDestroyed).toBe(true);
    expect(document.querySelector(".home")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid settings load calendars on demand, retry permission errors and retain the last valid selection",async()=>{
  let loads=0,preferences={...defaultPreferences,calendarSelection:{mac:["gone","work"] as string[]|null,google:["primary"]}};
  const view=mainHarness({
    settings:async()=>({preferences,version:"test"}),configure:async input=>{preferences=input.preferences;},
    macCalendars:async()=>{if (!loads++) throw Error("denied");return [{id:"work",title:"仕事"},{id:"home",title:"個人"}];},
  });
  const {document,window,settle,changes}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(8);};
  try {
    await settle();
    changes.dispatchEvent(new CustomEvent("revealSetting",{cancelable:true,detail:{destination:{page:"calendar",focus:"calendar.sources"},resolve:()=>{}}}));
    await settle();
    const source=document.querySelector<HTMLSelectElement>("[data-setting='calendar.sources'] select")!;
    expect(document.activeElement===source).toBe(true);
    expect(loads).toBe(0);
    await click(".calendar-picker-header button");
    expect(document.querySelector(".calendar-picker [role=alert]")?.textContent).toContain("アクセス権");
    await click(".calendar-picker-header .icon");
    await click(".calendar-unavailable button");
    expect(preferences.calendarSelection.mac).toEqual(["work"]);
    expect(document.querySelector<HTMLInputElement>(".calendar-choices input")?.disabled).toBe(true);
    await click(".calendar-choices label:last-child input");
    expect(preferences.calendarSelection.mac).toEqual(["home","work"]);
    await click("input[name=calendar]");
    await click("input[name=includeAllDay]");
    expect(preferences).toMatchObject({calendar:true,includeAllDay:true});
    source.value="google";source.dispatchEvent(new window.Event("change",{bubbles:true}));await settle(10);
    expect(preferences).toMatchObject({calendar:false,calendarSource:"google"});
    expect(document.querySelector<HTMLInputElement>("input[name=calendar]")?.disabled).toBe(true);
    expect(loads).toBe(2);
  } finally {view.dispose();}
});

test("Solid settings allow cancellation of Google authorization and refresh saved preferences on confirmed disconnect",async()=>{
  const auth=Promise.withResolvers<never>();
  let connected=true,cancels=0,disconnects=0;
  const view=mainHarness({
    settings:async()=>({preferences:{...defaultPreferences,calendar:connected,calendarSource:connected ? "both":"mac"},version:"test"}),
    googleStatus:async()=>({configured:true,calendar:connected,drive:connected,email:connected ? "user@example.org":undefined}),
    connectGoogle:()=>auth.promise,cancelGoogle:async()=>{cancels++;auth.reject(Error("cancelled"));},
    disconnectGoogle:async()=>{disconnects++;connected=false;view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences"}}));},
  });
  const {document,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(5);};
  try {
    await settle();await click('.window-navigation [aria-label="設定"]');await click("[data-page=calendar]");
    const actions="[data-category=calendar] fieldset > .actions";
    await click(actions+" > button");
    expect(document.querySelector<HTMLButtonElement>(".settings-dialog > .session button")?.disabled).toBe(true);
    await click("[data-category=calendar] [role=status] button");
    expect(cancels).toBe(1);
    await click(actions+" > button:nth-child(3)");
    await click(actions+" dialog[open] button");
    expect(disconnects).toBe(0);
    await click(actions+" > button:nth-child(3)");
    await click(actions+" dialog[open] button:last-child");
    expect(disconnects).toBe(1);
    expect(document.querySelector(".calendar-picker[data-provider=google]")).toBeNull();
    expect(document.querySelector<HTMLInputElement>("input[name=calendar]")?.checked).toBe(false);
  } finally {view.dispose();}
});

function botHarness(overrides:Partial<MainAPI>) {
  const view=settingsHarness(overrides);
  const {document,window,settle,click}=view;
  const type=async(selector:string,value:string)=>{
    const field=document.querySelector<HTMLInputElement>(selector)!;
    field.value=value;field.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
  };
  const model=async()=>{
    const panel=document.querySelector(".editor-dialog .chat-model-popup")!;
    Object.assign(panel,{hidePopover(){}});
    panel.dispatchEvent(Object.assign(new window.Event("toggle"),{newState:"open"}));await settle();
    await click(".editor-dialog .model-option");
  };
  return {...view,type,model};
}

test("Solid Bot creation keeps the blank draft under templates and saves only opted-in schedules once",async()=>{
  const pending=Promise.withResolvers<string>();
  const saves:Parameters<MainAPI["saveAgent"]>[0][]=[];
  const opened:unknown[]=[];
  const view=botHarness({
    saveAgent:async input=>{saves.push(input);return pending.promise;},
    mainChat:async location=>{opened.push(location);return {workspace:"workspace",location,configured:true,detached:false};},
  });
  const {click,settle,document,window,type}=view;
  const name='.new-agent [aria-label="Bot 名"]';
  try {
    await settle();await click("#sidebar-chat");await click('.agent-sidebar [aria-label="Bot を作成"]');
    await type(name,"original");
    await click(".browse-templates");await click(".gallery-actions button");
    const child=".agent-gallery + .editor-dialog";
    expect(document.querySelector<HTMLInputElement>(child+" "+name)?.value).toBe("Meeting Prep");
    await click(child+" .editor-dialog-actions button");
    await click('.agent-gallery [aria-label="閉じる"]');
    expect(document.querySelector<HTMLInputElement>(name)?.value).toBe("original");
    await click(".browse-templates");await click(".gallery-actions button");
    await click(child+" .template-schedules input");
    const form=document.querySelector(child+" form")!;
    for (let i=0;i<2;i++) form.dispatchEvent(new window.Event("submit",{bubbles:true,cancelable:true}));
    await settle();
    expect(saves).toHaveLength(1);
    expect(saves[0]).toMatchObject({name:"Meeting Prep",id:"",paused:true,revision:0,initialSchedules:[{trigger:"preparation"}]});
    expect(saves[0]!.soul).toContain("禁止事項");
    expect(saves[0]!.greeting).toBeUndefined();
    pending.resolve("prep");await settle(10);
    expect(document.querySelector(".editor-dialog")).toBeNull();
    expect(opened).toEqual([{scope:"agent",id:"prep",thread:""}]);
  } finally {view.dispose();}
});

test("Solid Bot greeting consent is cleared on effort or account changes and failed creation keeps the draft",async()=>{
  let accountRevision=4;
  const saves:Parameters<MainAPI["saveAgent"]>[0][]=[];
  const view=botHarness({
    agentModels:async()=>({unattended:null,intake:null,accountRevision}),
    saveAgent:async input=>{saves.push(input);throw Error("conflict");},
  });
  const {document,click,settle,select,type,changes,model}=view;
  const greeting=()=>document.querySelector<HTMLInputElement>(".agent-greeting input")!;
  try {
    await settle();await click("#sidebar-chat");await click('.agent-sidebar [aria-label="Bot を作成"]');
    await type('.new-agent [aria-label="Bot 名"]',"Memo");
    await type(".new-agent textarea","Check notes");
    await model();
    await click(".agent-greeting input");
    expect(greeting().checked).toBe(true);
    await select(".bot-model select","high");
    expect(greeting().checked).toBe(false);
    await click(".agent-greeting input");
    accountRevision++;changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences"}}));await settle();
    expect(greeting().checked).toBe(false);
    await click(".agent-greeting input");await click(".editor-dialog .primary");
    const choice={model:"chat",provider:"test",thinking:"high"};
    expect(saves[0]).toMatchObject({greeting:{...choice,accountRevision:5},unattended:{expected:null,choice}});
    expect(greeting().checked).toBe(false);
    expect(document.querySelector(".editor-dialog [role=alert]")?.textContent).toContain("conflict");
    await click(".editor-dialog-title button");await click(".editor-dialog-actions button");
    expect(document.querySelector<HTMLTextAreaElement>(".new-agent textarea")?.value).toBe("Check notes");
    await click(".editor-dialog-title button");await click(".editor-dialog-actions button:last-child");
    expect(document.querySelector(".editor-dialog")).toBeNull();
    expect(saves).toHaveLength(1);
  } finally {view.dispose();}
});

test("Solid Bot package cancels a URL read, drops late previews and imports only selected schedules",async()=>{
  type Review=NonNullable<Awaited<ReturnType<MainAPI["reviewAgentPackage"]>>>;
  const review:Review={token:"local",name:"Notes",avatar:"mascot:M1",color:"#abcdef",summary:"Brief",version:"1",
    files:[{path:"SOUL.md",size:20},{path:"bot.json",size:30}],skills:["notes"],commands:["run"],connectors:["calendar"],
    schedules:[{trigger:"daily",minutes:450,prompt:"Morning"},{trigger:"preparation",minutes:0,prompt:"Prep"}],
    tools:{allowed:[],denied:[],workers:{denied:["event_record"]}},unsupported:[{part:"memory",name:"skip me"}],inactive:[]};
  const remote=Promise.withResolvers<Review>(),late=Promise.withResolvers<{text:string}>();
  const discarded:unknown[]=[],imports:unknown[]=[],requests:Parameters<MainAPI["reviewAgentPackage"]>[0][]=[];
  const view=botHarness({
    reviewAgentPackage:async input=>{requests.push(input);return input.url ? remote.promise:review;},
    discardAgentPackage:async input=>{discarded.push(input);},
    previewAgentFile:async({path,offset})=>path==="SOUL.md" ? late.promise : offset ? {text:"last"}:{text:"<img>",next:7},
    importAgentPackage:async input=>{imports.push(input);return "new";},
    mainChat:async location=>({workspace:"workspace",location,configured:true,detached:false}),
  });
  const {click,settle,type,document,select}=view;
  const dialog=".agent-gallery + .editor-dialog";
  try {
    await settle();await click("#sidebar-chat");await click('.agent-sidebar [aria-label="Bot を作成"]');await click(".browse-templates");
    await type(".gallery-url input","https://example.invalid/bot.json");await click(".gallery-url button");
    expect(requests[0]).toMatchObject({url:"https://example.invalid/bot.json",language:"ja",requestId:expect.any(String)});
    await click('.agent-gallery [aria-label="閉じる"]');
    expect(discarded).toEqual([{requestId:requests[0]!.requestId}]);
    await click(".browse-templates");await click(".gallery-heading button");
    remote.resolve({...review,token:"stale"});await settle();
    expect(discarded.at(-1)).toEqual({token:"stale"});
    expect(document.querySelector(dialog)?.textContent).toContain("skip me");
    expect(document.querySelector(".package-policy")?.textContent).toContain("すべて禁止");
    expect(document.querySelector(".template-schedules input:checked")).toBeNull();
    await click(".package-tabs button:last-child");
    await select(".package-preview select","bot.json");
    late.resolve({text:"stale"});await settle();
    const preview=()=>document.querySelector(".package-preview pre");
    expect(preview()?.textContent).toBe("<img>");expect(preview()?.children.length).toBe(0);
    await click(".package-path button:last-child");expect(preview()?.textContent).toBe("last");
    await click(".package-path button");expect(preview()?.textContent).toBe("<img>");
    await click(".package-tabs button:first-child");
    await type(dialog+' [aria-label="Bot 名"]',"Imported");await click(".template-schedules label:last-child input");
    expect(imports).toBeEmpty();
    await click(dialog+" .primary");await settle();
    expect(imports).toEqual([{token:"local",name:"Imported",selected:[1]}]);
    expect(document.querySelectorAll("dialog[open]")).toHaveLength(0);
    expect(discarded).toHaveLength(2);
  } finally {view.dispose();}
});

const storedBot={id:"one",name:"First",soul:"Original",memory:"Memory",skills:[],paused:true,dreaming:false,revision:7};

const pendingQuestion={agent:"one",id:"question",revision:2,created:10,status:"open",kind:"question",title:"When?",
  body:"Choose a day",answer:null,options:["Today","Tomorrow"],recommended:1,thread:null,task:null} as const;
const inboxQuestion=()=>({...pendingQuestion,options:[...pendingQuestion.options]});
const inboxTask=():Awaited<ReturnType<MainAPI["inbox"]>>["tasks"][number]=>({
  id:"job",agent:"one",status:"completed",notice:"report",revision:4,created:15,seen:false,prompt:"Summary",
  thread:"result",meeting:null,placement:"active",resolution:null,searchGrant:null,origin:"manual",runMode:"manual",error:"",
});
const inboxPage=()=>({tasks:[inboxTask()],schedules:[],reminders:[],pendingRecordings:0});

test("Solid inbox shares counts, filters by Bot, ignores unrelated updates and drops obsolete pages",async()=>{
  let counts=0,reads=0,items=0;
  const changesSeen:unknown[]=[],queries:unknown[]=[];
  const late=Promise.withResolvers<ReturnType<typeof inboxPage>>();
  const view=botHarness({
    agentRoster:async()=>[storedBot,{...storedBot,id:"two",name:"Second"}],
    inboxCounts:async()=>{counts++;return {total:2,byAgent:{one:2}};},
    inbox:async query=>{
      queries.push(query);
      if (query.filter==="active") return late.promise;
      if (query.before) return {...inboxPage(),tasks:[{...inboxTask(),id:"old",prompt:"Previous"}]};
      if (!reads++) throw Error("Bot が見つかりません。");
      return {...inboxPage(),next:"cursor"};
    },
    inboxItems:async()=>{items++;return {items:[inboxQuestion()]};},
    changeTask:async input=>{changesSeen.push(input);},
  });
  const {document,changes,settle,click,select}=view;
  try {
    await settle();await click("#sidebar-chat");
    expect(counts).toBe(1);
    expect(document.querySelector(".home-inbox")?.textContent).toContain("未読 2 件");
    expect(document.querySelector(".sidebar-inbox .agent-count")?.textContent).toBe("2");
    expect(queries).toBeEmpty();
    await click(".home-inbox");
    expect(document.querySelector(".agent-tasks [role=alert]")?.textContent).toContain("Bot が見つかりません。");
    view.setLanguage("en");await settle();
    expect(document.querySelector(".agent-tasks [role=alert]")?.textContent).toContain("Bot not found.");
    expect(reads).toBe(1);
    view.setLanguage("ja");await settle();
    await click(".agent-tasks [role=alert] button");
    await click(".agent-filters [value=unread]");await click(".agent-sidebar-row button");
    expect(queries.at(-1)).toMatchObject({agent:"one",filter:"unread"});
    expect(document.querySelector(".inbox-automation")?.textContent).toContain("停止中");
    const count=queries.length,before=items;
    const change=(agent:string)=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent}}));
    change("two");await settle();
    expect(queries).toHaveLength(count);expect(items).toBe(before);
    change("one");change("one");await settle();
    expect(queries).toHaveLength(count+1);expect(items).toBe(before+1);
    await click(".agent-tasks > .actions button");
    expect(queries.at(-1)).toEqual({agent:"one",filter:"unread",before:"cursor"});
    expect(document.querySelector(".inbox-item")).toBeNull();
    expect(document.querySelector(".agent-tasks")?.textContent).toContain("Previous");
    await click(".agent-filters [value=active]");
    expect(items).toBe(before+1);
    await select(".agent-tasks header select","two");await click(".agent-filters [value=resolved]");
    late.resolve({...inboxPage(),tasks:[{...inboxTask(),prompt:"Late page"}]});await settle();
    expect(queries.at(-1)).toMatchObject({agent:"two",filter:"resolved"});
    expect(document.querySelector(".agent-tasks")?.textContent).not.toContain("Late page");
    await click(".sidebar-inbox");
    expect(queries.at(-1)).toMatchObject({agent:undefined,filter:"resolved"});
    await click('.window-navigation [aria-label="戻る"]');
    expect(queries.at(-1)).toMatchObject({agent:"two",filter:"resolved"});
    await click('.window-navigation [aria-label="ダッシュボード"]');
    const length=queries.length;
    change("two");await settle();
    expect(queries).toHaveLength(length);
    expect(changesSeen).toBeEmpty();
  } finally {view.dispose();}
});

test("Solid inbox preserves drafts and focus on refresh, pages incrementally, confirms discard and sends one decision",async()=>{
  const calls:unknown[]=[],pages:unknown[]=[];
  const send=Promise.withResolvers<void>();
  const view=botHarness({
    agentRoster:async()=>[storedBot],
    inboxItems:async input=>{
      pages.push(input.before);
      return input.before ? {items:[{...inboxQuestion(),id:"news",kind:"report",title:"News"}]}:{items:[inboxQuestion()],next:"cursor"};
    },
    decideItem:async input=>{calls.push(input);if (calls.length===1) throw Error("retry me");return send.promise;},
  });
  const {document,changes,settle,click,window}=view;
  const field=()=>document.querySelector<HTMLTextAreaElement>(".inbox-item textarea")!;
  try {
    await settle();await click("#sidebar-chat");await click(".sidebar-inbox");
    await click(".item-choices button:last-child");
    const initial=field();initial.focus();
    expect(initial.value).toBe("Tomorrow");
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent:"one"}}));await settle();
    expect(field()===initial && document.activeElement===initial).toBe(true);
    await click(".item-more");
    expect(pages).toEqual([undefined,undefined,"cursor"]);
    expect(document.querySelectorAll(".inbox-item")).toHaveLength(2);
    await click(".inbox-item .actions > button");
    expect(document.querySelector(".inbox-item dialog[open]")).not.toBeNull();
    await click(".inbox-item dialog button");
    expect(calls).toBeEmpty();
    await click(".agent-filters [value=active]");await click(".agent-filters [value=all]");
    expect(field().value).toBe("Tomorrow");
    field().dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",isComposing:true,bubbles:true}));await settle();
    expect(calls).toBeEmpty();
    await click(".inbox-item .primary");
    expect(document.querySelector(".inbox-item [role=alert]")?.textContent).toContain("retry me");
    expect(field().value).toBe("Tomorrow");
    for (let i=0;i<2;i++) field().form!.dispatchEvent(new window.Event("submit",{bubbles:true,cancelable:true}));
    await settle();
    expect(calls).toEqual([0,1].map(()=>({agent:"one",id:"question",revision:2,action:"answer",answer:"Tomorrow"})));
    send.resolve();await settle();
    expect(window.sessionStorage.getItem("item-reply:one:question:2")).toBeNull();
  } finally {view.dispose();}
});

test("Solid inbox keeps only confirmed answers through IME, duplicate updates and navigation",async()=>{
  const calls:unknown[]=[];
  const view=botHarness({
    inboxItems:async()=>({items:[inboxQuestion()]}),
    decideItem:async input=>{calls.push(input);throw Error("回答の内容を確認してください。");},
  });
  const {document,window,changes,settle,click,type,setLanguage}=view;
  const selector=".inbox-item textarea";
  const draft=()=>window.sessionStorage.getItem("item-reply:one:question:2");
  try {
    await settle();await click("#sidebar-chat");await click(".sidebar-inbox");
    await click(".item-choices button:last-child");
    const field=document.querySelector<HTMLTextAreaElement>(selector)!;
    field.focus();
    const fire=(name:string)=>field.dispatchEvent(new window.Event(name,{bubbles:true}));
    fire("compositionstart");await type(selector,"Tomorrowごご");
    for (let i=0;i<2;i++) changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent:"one"}}));
    await settle();
    expect(draft()).toBe("Tomorrow");
    expect(document.activeElement).toBe(field);
    expect(field.value).toBe("Tomorrowごご");
    field.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true,cancelable:true}));
    field.form!.dispatchEvent(new window.Event("submit",{bubbles:true,cancelable:true}));
    await click(".agent-filters [value=active]");
    expect(calls).toBeEmpty();
    expect(field.isConnected).toBe(true);
    field.value="Tomorrow午後";fire("compositionend");await settle();
    expect(draft()).toBe("Tomorrow午後");
    fire("compositionstart");await type(selector,"Tomorrow午後じ");
    field.value="Tomorrow午後";fire("compositionend");await settle();
    await click(".agent-filters [value=active]");await click(".agent-filters [value=all]");
    expect(document.querySelector<HTMLTextAreaElement>(selector)?.value).toBe("Tomorrow午後");
    await click(".inbox-item .primary");
    expect(document.querySelector(".inbox-item [role=alert]")?.textContent).toBe("回答の内容を確認してください。");
    const restored=document.querySelector<HTMLTextAreaElement>(selector)!;
    restored.focus();restored.dispatchEvent(new window.Event("compositionstart",{bubbles:true}));
    await type(selector,"Tomorrow午後じ");restored.blur();await settle();
    expect(restored.value).toBe("Tomorrow午後");
    expect(document.querySelector("[data-composing]")).toBeNull();
    setLanguage("en");await settle();
    expect(document.querySelector(".inbox-item [role=alert]")?.textContent).toBe("Check your answer and try again.");
    expect(draft()).toBe("Tomorrow午後");
    expect(calls).toEqual([{agent:"one",id:"question",revision:2,action:"answer",answer:"Tomorrow午後"}]);
  } finally {view.dispose();}
});

test("Solid inbox assigns once with only the reviewed meeting scope and keeps the task draft if permissions change",async()=>{
  let bot={...storedBot,paused:false,workerDenied:["query_projects"]};
  const assigned:unknown[]=[];
  const view=botHarness({
    agentRoster:async()=>[bot],agentProfile:async()=>bot,
    assignTask:async input=>{assigned.push(input);return "job";},
  });
  const {document,changes,settle,click,type,window}=view;
  try {
    await settle();
    changes.dispatchEvent(new CustomEvent("showMain",{detail:{view:"inbox",location:{scope:"agent",id:"one",thread:""}}}));await settle();
    const button=".agent-task-toolbar .primary",grant=".editor-dialog .agent-sharing input";
    await click(button);await type(".editor-dialog textarea","Please prepare");await click(grant);
    expect(document.querySelector<HTMLInputElement>(grant)?.checked).toBe(true);
    bot={...bot,revision:8,workerDenied:["get_meeting_transcript"]};
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"agents",id:"one"}}));await settle();
    expect(document.querySelector<HTMLInputElement>(grant)?.checked).toBe(false);
    expect(document.querySelector<HTMLTextAreaElement>(".editor-dialog textarea")?.value).toBe("Please prepare");
    expect(assigned).toBeEmpty();
    const form=document.querySelector(".editor-dialog form")!;
    for (let i=0;i<2;i++) form.dispatchEvent(new window.Event("submit",{bubbles:true,cancelable:true}));
    await settle();
    expect(assigned).toEqual([{agent:"one",prompt:"Please prepare",meetingTools:undefined}]);
    await click(button);await type(".editor-dialog textarea","Search");await click(grant);await click(".editor-dialog .primary");
    expect(assigned[1]).toEqual({agent:"one",prompt:"Search",meetingTools:["query_meetings","query_projects","get_meetings"]});
    expect(document.querySelector("dialog[open]")).toBeNull();
  } finally {view.dispose();}
});

test("Solid inbox keeps task state separate from read state, cancels queued work and invalidates a changed retry destination",async()=>{
  const calls:unknown[]=[];
  const retry={provider:"test",model:"chat",connection:"a"};
  const task=inboxTask();
  task.status="failed";task.retryDestination=retry;task.thread=null;
  task.queued=[{runId:"follow",preview:"Follow up",created:20,model:"chat",provider:"test"}];
  const view=botHarness({
    agentRoster:async()=>[{...storedBot,paused:false}],
    inbox:async()=>({...inboxPage(),tasks:[structuredClone(task)]}),
    changeTask:async input=>{calls.push(input);},resolveTask:async input=>{calls.push(input);},
    cancelQueuedRequest:async input=>{calls.push(input);},
  });
  const {document,click,changes,settle,select}=view;
  const update=async()=>{changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent:"one"}}));await settle();};
  const target={agent:"one",id:"job",revision:4};
  const actions=".agent-task > .actions";
  try {
    await settle();await click("#sidebar-chat");await click(".sidebar-inbox");
    expect(calls).toBeEmpty();
    await click(".queued-requests li > button");await click(".queued-requests dialog[open] button:last-child");
    expect(calls.pop()).toEqual({agent:"one",id:"job",runId:"follow"});
    await select(".task-resolution select","done");
    expect(calls.pop()).toEqual({...target,placement:"active",status:"failed",expected:null,resolution:"done"});
    await click(actions+" > button:last-child");
    expect(calls.pop()).toMatchObject({...target,action:"seen"});
    await click(actions+" > button:first-child");
    expect(document.querySelector(actions+" dialog[open]")?.textContent).toContain("chat");
    task.retryDestination={...retry,connection:"changed"};
    await update();
    expect(document.querySelector(actions+" dialog[open]")).toBeNull();expect(calls).toBeEmpty();
    await click(actions+" > button:first-child");await click(actions+" dialog[open] button:last-child");
    expect(calls.pop()).toEqual({...target,action:"retry",expected:task.retryDestination});
    task.hold="revoked";await update();
    expect(document.querySelector(actions)?.textContent).not.toContain("再試行");
    task.status="running";task.hold=null;task.retryDestination=undefined;await update();
    await click(actions+" > button:first-child");
    expect(calls.pop()).toMatchObject({...target,action:"cancel"});
  } finally {view.dispose();}
});

test("Solid inbox replies resume tasks only on a user action and open results at the matched position",async()=>{
  const calls:unknown[]=[],opened:unknown[]=[];
  const task={...inboxTask(),resultPosition:15};
  const view=botHarness({
    agentRoster:async()=>[{...storedBot,paused:false}],
    inbox:async()=>({...inboxPage(),tasks:[{...task}]}),
    replyTask:async input=>{calls.push(input);},
    changeTask:async input=>{calls.push(input);},
    mainChat:async location=>{opened.push(location);return {workspace:"workspace",configured:true,detached:false,location};},
    conversations:async input=>({...conversation(input.thread!),agentThread:"result"}),
  });
  const {document,click,changes,settle,type}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".sidebar-inbox");
    const row=".agent-task > .actions";
    await click(row+" > button:nth-child(2)");
    const field=document.querySelector<HTMLTextAreaElement>(".task-response textarea")!;
    field.dispatchEvent(new view.window.Event("compositionstart",{bubbles:true}));
    await type(".task-response textarea","ね");
    expect(view.window.sessionStorage.getItem("task-reply:one:job:4")).toBeNull();
    field.value="Next";field.dispatchEvent(new view.window.Event("compositionend",{bubbles:true}));await settle();
    expect(view.window.sessionStorage.getItem("task-reply:one:job:4")).toBe("Next");
    await click(".task-response .primary");
    expect(calls).toEqual([{id:"job",agent:"one",revision:4,action:"followUp",prompt:"Next"}]);
    await click(row+" > button:first-child");
    expect(calls.at(-1)).toMatchObject({action:"seen",revision:4});
    expect(opened.at(-1)).toMatchObject({scope:"agent",id:"one",thread:"result",position:15});
    await click(".main-chat .thread-bar button");
    expect(document.querySelector(".agent-tasks")).not.toBeNull();
    task.notice="question";task.revision++;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent:"one"}}));await settle();
    await type(".task-response textarea","Confirmed");await click(".task-response .primary");
    expect(calls.at(-1)).toEqual({id:"job",agent:"one",revision:5,action:"answer",prompt:"Confirmed"});
  } finally {view.dispose();}
});

test("Solid inbox avoids model lookups for local rows and requires a resolved destination before retry",async()=>{
  let lookups=0,link:string|null=null;
  const task=inboxTask();
  const view=botHarness({
    agentRoster:async()=>[{...storedBot,paused:false}],
    inbox:async()=>({...inboxPage(),tasks:[{...task}]}),
    inboxItems:async()=>({items:[{...inboxQuestion(),thread:link}]}),
    models:async()=>{if (!lookups++) throw Error("offline");return [{provider:"Pi",model:"unity-task",workspace:"demo",service:"mail"}];},
  });
  const {click,document,changes,settle}=view;
  const update=async()=>{changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent:"one"}}));await settle();};
  try {
    await settle();await click("#sidebar-chat");await click(".sidebar-inbox");
    expect(lookups).toBe(0);
    expect(document.querySelector(".inbox-item .actions .quiet")).toBeNull();
    task.status="failed";task.thread=null;link="linked";
    task.retryDestination={provider:"Pi",model:"unity-task",connection:"x"};
    await update();
    expect(document.querySelector(".inbox-item .actions .quiet")?.textContent).toContain("関連するタスク");
    const retry=()=>document.querySelector<HTMLButtonElement>(".agent-task:not(.inbox-item) .actions > button")!;
    expect(retry().disabled).toBe(true);
    await click(".agent-tasks [role=alert] button");
    expect(retry().disabled).toBe(false);
    retry().click();await settle();
    expect(document.querySelector(".agent-task dialog[open]")?.textContent).toContain("demo / mail");
    await click(".agent-task dialog[open] button");
    link=null;await update();
    expect(document.querySelector(".inbox-item .actions .quiet")).toBeNull();
    expect(lookups).toBe(2);
  } finally {view.dispose();}
});

test("Solid Bot identity, profile and model saves cover distinct fields and keep local edits through conflicts",async()=>{
  let current:Awaited<ReturnType<MainAPI["agentModels"]>>={unattended:null,intake:null},attempts=0;
  const identity:unknown[]=[],profiles:unknown[]=[],models:unknown[]=[];
  const view=botHarness({
    agentRoster:async()=>[storedBot],agentProfile:async()=>{if (!attempts++) throw Error("offline");return storedBot;},
    agentModels:async()=>current,saveAgentModels:async input=>{models.push(input);return input.id;},
    saveAgentIdentity:async input=>{identity.push(input);return input.id;},
    saveAgent:async input=>{profiles.push(input);if (profiles.length===1) throw Error("stale profile");return input.id;},
  });
  const {document,click,changes,model,settle,type}=view;
  const save=".editor-dialog .primary",settings=".agent-row-menu button:nth-child(2)";
  try {
    await settle();await click("#sidebar-chat");
    Object.assign(document.querySelector(".agent-row-menu")!,{hidePopover(){}});
    await click(".agent-row-menu button:first-child");
    expect(document.querySelector(".editor-dialog [role=alert]")?.textContent).toContain("offline");
    await click(save);
    await type('[data-setting="agent.name"] input',"Renamed");
    await type('[data-setting="agent.name"] input',"First ");
    expect(document.querySelector<HTMLButtonElement>(save)?.disabled).toBe(true);
    await type('[data-setting="agent.name"] input',"Renamed");
    await click(".avatar-trigger");await click('.avatar-choices input[value="H2"]');await click(".avatar-heading button");
    await click(save);
    expect(identity).toEqual([{id:"one",revision:7,name:"Renamed",avatar:"mascot:H2",color:expect.any(String)}]);
    expect(profiles).toBeEmpty();
    await click(settings);await model();await click(save);
    expect(models).toEqual([{id:"one",unattended:{expected:null,choice:{provider:"test",model:"chat"}}}]);
    expect(profiles).toBeEmpty();
    await click(settings);
    await click('[data-setting="agent.soul"] button');
    await type('[data-setting="agent.soul"] textarea',"Changed");
    await type(".worker-limits textarea","event_record、query_*, event_record");
    expect(document.querySelector(".worker-limits")?.textContent).toContain("取り込み元はすべて停止");
    expect(document.querySelector<HTMLInputElement>('input[value="query_meetings"]')?.disabled).toBe(true);
    await model();
    current={...current,unattended:{provider:"other",model:"elsewhere"}};
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"agents",id:"one"}}));await settle();
    expect(document.querySelector<HTMLButtonElement>(save)?.disabled).toBe(true);
    await click(".automation-model [role=alert] button");
    await click(save);
    expect(document.querySelector(".editor-dialog [role=alert]")?.textContent).toContain("stale profile");
    expect(document.querySelector<HTMLTextAreaElement>('[data-setting="agent.soul"] textarea')?.value).toBe("Changed");
    await click(save);
    expect(profiles).toEqual([0,1].map(()=>({...storedBot,soul:"Changed",workerDenied:["event_record","query_*"],unattended:undefined})));
    expect(document.querySelector(".editor-dialog")).toBeNull();
  } finally {view.dispose();}
});

test("Solid Bot removal is cancellable, keeps the folder by default and drops deleted history",async()=>{
  const removed:unknown[]=[];
  const view=botHarness({
    agentRoster:async()=>removed.length ? [] : [storedBot],agentProfile:async()=>storedBot,
    removeAgent:async input=>{removed.push(input);view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"agents",id:"one"}}));},
  });
  const {click,document,settle}=view;
  try {
    await settle();await click("#sidebar-chat");
    Object.assign(document.querySelector(".agent-row-menu")!,{hidePopover(){}});
    await click(".agent-sidebar-row button");
    await click(".agent-row-menu button:nth-child(2)");
    await click(".package-actions .editor-remove");
    await click(".editor-fields input");await click(".editor-dialog-actions button:first-child");
    expect(document.querySelector(".package-actions")).not.toBeNull();
    await click(".editor-dialog-title button");
    expect(removed).toBeEmpty();
    await click(".agent-row-menu button:last-child");
    await click(".editor-remove");
    expect(removed).toEqual([{id:"one",revision:7,trashHome:false}]);
    expect(document.querySelector(".home")).not.toBeNull();
    expect(document.querySelector(".agent-sidebar-row")).toBeNull();
    expect(document.querySelector<HTMLButtonElement>('.window-navigation [aria-label="戻る"]')?.disabled).toBe(true);
  } finally {view.dispose();}
});

test("Solid Bot settings requests from detached chat respect the current editor",async()=>{
  const view=botHarness({});
  const {changes,document,settle,click}=view;
  const request=async()=>{changes.dispatchEvent(new CustomEvent("showMain",{detail:{view:"settings"}}));await settle(10);};
  try {
    await settle();await click("#sidebar-chat");await click('.agent-sidebar [aria-label="Bot を作成"]');
    await request();
    expect(document.querySelector(".settings-dialog[open]")).toBeNull();
    await click(".editor-dialog-title button");
    await request();
    expect(document.querySelector(".settings-dialog[open] [data-page=providers][aria-current=page]")).not.toBeNull();
  } finally {view.dispose();}
});

test("Solid Bot sidebar opens only the latest selection and keeps tasks out of the active conversation",async()=>{
  const bots=[{id:"one",name:"First"},{id:"two",name:"Second"}];
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["refreshChat"]>>>();
  let loads=0;
  const reads:unknown[]=[],opened:unknown[]=[];
  const view=settingsHarness({
    agentRoster:async()=>{if (!loads++) throw Error("offline");return bots.map(bot=>({...bot,paused:false}));},
    refreshChat:async input=>{
      if (input.scope==="personal") return {threads:[],atCapacity:false};
      reads.push(input);
      if (input.id==="one") return late.promise;
      return {threads:[],atCapacity:false,agentThread:"b"};
    },
    mainChat:async location=>{
      opened.push(location);
      return {workspace:"workspace",configured:true,detached:false,location,agent:{...bots[1]!,soul:"",memory:"",skills:[],dreaming:false,revision:1,paused:false}};
    },
    conversations:async input=>({...conversation(input.thread!),agentThread:"b"}),
  });
  const {document,changes,settle,click}=view;
  const change=(detail:unknown)=>changes.dispatchEvent(new CustomEvent("changed",{detail}));
  try {
    await settle();await click("#sidebar-chat");
    expect(document.querySelector(".agent-sidebar [role=alert]")?.textContent).toContain("offline");
    await click(".agent-sidebar [role=alert] button");
    expect(document.querySelectorAll(".agent-sidebar-row")).toHaveLength(2);
    await click(".agent-sidebar-row button");await click(".agent-sidebar-row + .agent-sidebar-row button");
    late.resolve({threads:[],atCapacity:false,agentThread:"a"});await settle();
    expect(reads).toEqual(bots.map(({id})=>({scope:"agent",id,thread:"",changed:[],includePage:false})));
    expect(opened).toEqual([{scope:"agent",id:"two",thread:"b"}]);
    expect(document.querySelector(".main-chat")?.textContent).toContain("answer b");
    const selected=document.querySelector('.agent-sidebar-row button[aria-current="true"]');
    expect(selected?.textContent).toContain("Second");
    change({kind:"tasks",agent:"one"});await settle();
    expect(loads).toBe(2);
    bots[0]!.name="Renamed";change({kind:"agents",id:"one"});await settle();
    expect(document.querySelector(".agent-sidebar-row")?.textContent).toContain("Renamed");
    expect(document.querySelector('.agent-sidebar-row button[aria-current="true"]')===selected).toBe(true);
    expect(opened).toHaveLength(1);
    await click('.window-navigation [aria-label="戻る"]');
    expect(document.querySelector(".home")).not.toBeNull();
    await click('.window-navigation [aria-label="サイドバーを閉じる"]');
    change({kind:"agents",id:"two"});await settle();
    expect(loads).toBe(3);
  } finally {view.dispose();}
});

test("Solid schedule preserves the chosen occurrence, scroll and plain text preview across refresh and navigation",async()=>{
  const start=new Date().setHours(10,0,0,0),tomorrow=new Date(start);
  tomorrow.setDate(tomorrow.getDate()+1);
  const first={event:"weekly",start,end:start+3600000,title:"first",autoRecord:false};
  const second={...first,event:"other",title:"other",provider:"google" as const,participation:"invitee" as const,hasCalendarPage:true,canRespond:true};
  const next={...first,start:+tomorrow,end:+tomorrow+3600000,title:"next"};
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["eventPreview"]>>>();
  const opened:unknown[]=[],drafted:unknown[]=[];
  let offline=false;
  const view=settingsHarness({
    overview:async()=>({...projectOverview([]),calendarEnabled:true,calendarSource:"both"}),
    upcoming:async()=>{
      if (offline) throw Error("offline");
      return {events:[first,second,{...first,event:"holiday",title:"day",allDay:true},next].map(item=>({...item})),
        missing:["mac"],gaps:[{start:first.end,end:first.end+3600000}]};
    },
    eventPreview:async slot=>slot.event===first.event && slot.start===start ? late.promise :
      {location:slot.event,description:"<img src='fake'>",participants:"A, B",rooms:["room"]},
    openCalendarPage:async slot=>{opened.push(slot);},
    draft:async({occurrence})=>{drafted.push(occurrence);return detail("linked");},
  });
  const {document,click,settle}=view;
  const title=()=>document.querySelector(".event-sheet h2")?.textContent;
  try {
    await settle();await click(".home .agenda-more button:last-child");
    expect(title()).toBe("first");
    expect(document.querySelector(".schedule .agenda-warning")).not.toBeNull();
    expect(document.querySelector(".schedule-day button:disabled")).not.toBeNull();
    expect(document.querySelector(".schedule-gap")?.textContent).toContain("空き");
    expect(document.querySelectorAll(".day-band")).toHaveLength(2);
    const grid=document.querySelector(".day-scroll")!;
    grid.scrollTop=95;
    await click(".day-all");expect(title()).toBe("day");
    await click(".day-band + .day-band");
    late.resolve({location:"stale",description:"",participants:""});await settle();
    expect(title()).toBe("other");
    expect(document.querySelector(".event-body")?.textContent).toContain("room");
    expect(document.querySelector(".event-description")?.textContent).toContain("<img");
    expect(document.querySelector(".event-body img, .event-status select")).toBeNull();
    expect(document.querySelector(".calendar-page")?.textContent).toContain("Google カレンダーで回答");
    await click(".calendar-page");
    expect(opened).toEqual([{event:"other",start}]);
    expect(document.querySelector(".day-scroll")?.scrollTop).toBe(95);
    expect(document.querySelector(".day-band[aria-pressed=true]")?.textContent).toContain("other");
    await click(".event-actions button");
    expect(drafted).toEqual(opened);
    await click('.window-navigation [aria-label="戻る"]');
    expect(title()).toBe("other");
    await click(".schedule-day button:last-child");expect(title()).toBe("next");
    await click(".schedule-day button:last-child");
    expect(document.querySelector(".schedule")?.textContent).toContain("この日に表示する予定はありません");
    await click(".schedule-day button:first-child");expect(title()).toBe("next");
    offline=true;await click(".schedule .agenda-heading button");
    expect(title()).toBeUndefined();
    expect(document.querySelector(".schedule [role=alert]")).not.toBeNull();
    offline=false;await click(".schedule .agenda-heading button");
    expect(title()).toBe("next");
  } finally {view.dispose();}
});

test("Solid calendar keeps the schedule during display changes but clears it before a new calendar loads",async()=>{
  const start=new Date().setHours(10,0,0,0);
  const item={event:"work",title:"team",start,end:start+3600000,autoRecord:false};
  const next=Promise.withResolvers<Awaited<ReturnType<MainAPI["upcoming"]>>>();
  let reads=0;
  const view=settingsHarness({
    overview:async()=>({...projectOverview([]),calendarEnabled:true}),
    upcoming:async()=>++reads===1 ? {events:[item],missing:[]} : next.promise,
  });
  const {document,click,settle,setLanguage,changes}=view;
  try {
    await settle();await click(".home .agenda-more button:last-child");
    const grid=document.querySelector(".day-scroll")!;
    grid.scrollTop=125;
    const row=document.querySelector(".day-band")!;
    setLanguage("en");
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences",agendaUnchanged:true}}));await settle();
    expect(reads).toBe(1);
    expect(document.querySelector(".day-scroll")).toBe(grid);
    expect(grid.scrollTop).toBe(125);
    expect(document.querySelector(".day-band[aria-pressed=true]")).toBe(row);
    expect(document.querySelector(".schedule h1")?.textContent).toBe("Schedule");
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences"}}));await settle();
    expect(reads).toBe(2);
    expect(grid.isConnected).toBe(false);
    expect(document.querySelector(".schedule")?.textContent).not.toContain("team");
    next.resolve({events:[{...item,event:"personal",title:"new"}],missing:[]});await settle();
    expect(document.querySelector(".event-sheet h2")?.textContent).toBe("new");
  } finally {view.dispose();}
});

test("Solid calendar retranslates existing errors without retrying an action or a preview",async()=>{
  const start=new Date().setHours(10,0,0,0);
  const item={event:"work",title:"team",start,end:start+3600000,autoRecord:false,hasCalendarPage:true,provider:"mac" as const};
  const preview="予定が見つかりません。カレンダーを確認してください。",action="カレンダーで予定を開けませんでした。";
  let previews=0,opens=0;
  const view=settingsHarness({
    overview:async()=>({...projectOverview([]),calendarEnabled:true}),
    upcoming:async()=>({events:[item],missing:[]}),
    eventPreview:async()=>{previews++;throw Error(preview);},
    openCalendarPage:async()=>{opens++;throw Error(action);},
  });
  const {document,click,settle,setLanguage}=view;
  const errors=()=>Array.from(document.querySelectorAll(".event-sheet [role=alert]"),node=>node.textContent);
  try {
    await settle();await click(".home .agenda-more button:last-child");await click(".calendar-page");
    expect(errors()).toEqual([action,preview]);
    const before=previews;
    setLanguage("en");await settle();
    expect(errors()).toEqual(["Could not open the event in Calendar.","Event not found. Check your calendar."]);
    setLanguage("ja");await settle();
    expect(errors()).toEqual([action,preview]);
    expect(previews).toBe(before);
    expect(opens).toBe(1);
  } finally {view.dispose();}
});

test("Solid schedule keeps meeting shortcuts and does not move back after a delayed join",async()=>{
  const start=new Date().setHours(11,0,0,0),target={event:"invite",start,host:"meet.google.com"};
  const plan={capture:"display",liveCanvas:false,analyzeCaptures:true} as const;
  const joined=Promise.withResolvers<string>();
  const requests:unknown[]=[];
  const view=settingsHarness({
    overview:async()=>({...projectOverview([]),calendarEnabled:true,joinPlan:plan}),
    upcoming:async()=>({events:[{...target,title:"team",end:start+3600000,autoRecord:false,
      provider:"mac",participation:"organizer",canRespond:true}],missing:[]}),
    joinAndRecord:async input=>{requests.push(input);return joined.promise;},
  });
  const {document,window,click,settle}=view;
  try {
    await settle();
    document.querySelector("#search")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"1",metaKey:true,bubbles:true}));
    await settle();
    const title=()=>document.querySelector<HTMLInputElement>(".meeting-preview .meeting-title")?.value;
    expect(title()).toBe("a");
    await click(".sidebar-schedule .agenda-more button");
    expect(document.querySelector(".schedule select")).toBeNull();
    expect(document.querySelector(".schedule .join")?.textContent).toContain("主画面全体を自動撮影");
    await click(".schedule .join");
    expect(requests).toEqual([{...target,plan}]);
    await click('.window-navigation [aria-label="戻る"]');
    joined.resolve("joined");await settle();
    expect(title()).toBe("a");
  } finally {view.dispose();}
});

test("Solid calendar serializes Mac replies through refresh and shows the confirmed response in the meeting",async()=>{
  const start=new Date().setHours(12,0,0,0);
  const item={event:"invite",start,end:start+3600000,title:"team",provider:"mac",participation:"invitee",autoRecord:false,canRespond:true} as const;
  let response="unconfirmed" as "unconfirmed"|"accepted";
  const sent=Promise.withResolvers<void>(),refreshed=Promise.withResolvers<void>();
  const replies:unknown[]=[];
  let reads=0;
  const view=settingsHarness({
    overview:async()=>({...projectOverview([]),calendarEnabled:true}),
    upcoming:async({refresh})=>{
      reads++;
      if (refresh) await refreshed.promise;
      return {events:[{...item,response}],missing:[]};
    },
    draft:async()=>({...detail("linked"),draftEvent:{event:item.event,start,participants:""}}),
    respondEvent:async input=>{
      replies.push(input);
      if (replies.length>1) throw Error("changed");
      await sent.promise;response="accepted";
    },
  });
  const {document,click,select,window,settle}=view;
  const selector=".event-status select";
  try {
    await settle();await click(".home .agenda-more button:last-child");
    expect(document.querySelector<HTMLSelectElement>(selector)?.selectedIndex).toBe(-1);
    await select(selector,"accepted");
    expect(document.querySelector(".event-status[data-response=unconfirmed] select:disabled")).not.toBeNull();
    await select(selector,"declined");
    sent.resolve();await settle();
    const before=reads;
    window.dispatchEvent(new window.Event("focus"));await settle();
    expect(reads).toBe(before);
    expect(document.querySelector(selector+":disabled")).not.toBeNull();
    refreshed.resolve();await settle();
    expect(replies).toEqual([{event:item.event,start,title:item.title,end:item.end,expected:"unconfirmed",response:"accepted"}]);
    expect(document.querySelector<HTMLSelectElement>(".event-status[data-response=accepted] select")?.disabled).toBe(false);
    await click(".event-actions button");
    await select(".linked-event "+selector,"tentative");
    expect(replies[1]).toMatchObject({expected:"accepted",response:"tentative"});
    expect(document.querySelector(".linked-event [role=alert]")?.textContent).toContain("changed");
    expect(document.querySelector<HTMLSelectElement>(selector)?.value).toBe("accepted");
  } finally {view.dispose();}
});

test("Solid calendar ignores obsolete replies and stays independent of local meetings when offline",async()=>{
  const stale=Promise.withResolvers<Awaited<ReturnType<MainAPI["upcoming"]>>>();
  const loads:boolean[]=[];
  const view=mainHarness({
    overview:async()=>({...projectOverview([]),calendarEnabled:true}),
    upcoming:async({refresh})=>{
      loads.push(!!refresh);
      if (loads.length===1) return stale.promise;
      if (loads.length===2) throw Error("offline");
      return {events:[],missing:[]};
    },
  });
  const {document,changes,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle();
    expect(loads).toEqual([false]);
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"calendar"}}));await settle();
    stale.resolve({events:[],missing:[]});await settle();
    expect(document.querySelector(".home .agenda [role=alert]")?.textContent).toContain("予定を取得できません");
    await click(".home .agenda-warning button");
    expect(document.querySelector("section[data-category=calendar]")).not.toBeNull();
    await click(".settings-dialog > .session button");
    await click('.home .agenda [aria-label="予定を更新"]');
    expect(document.querySelector(".home .agenda-list")?.textContent).toContain("今日これからの予定はありません");
    await click(".home header button");
    expect(document.querySelector<HTMLInputElement>(".meeting-title")?.value).toBe("draft");
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"calendar"}}));await settle();
    expect(loads).toEqual([false,false,true,false]);
    await click("#sidebar-projects");
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"calendar"}}));await settle();
    expect(loads).toHaveLength(4);
  } finally {view.dispose();}
});

test("Solid calendar uses the selected occurrence across days and reopens a stored meeting as editable",async()=>{
  const start=Date.now(),event="weekly";
  const items=[start,start+86400000].map((time,index)=>({start:time,event,end:time+3600000,title:"weekly "+index,autoRecord:false}));
  const resolved:unknown[]=[];
  const view=mainHarness({
    overview:async()=>({...projectOverview([]),calendarEnabled:true,calendarSource:"both"}),
    upcoming:async()=>({events:items,missing:["google"]}),
    draft:async({occurrence})=>{
      resolved.push(occurrence);
      return {...detail("linked"),metadata:{favorite:false,trashed:false,participants:"",projectId:null}};
    },
  });
  const {document,changes,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle();};
  try {
    await settle();
    expect(document.querySelector(".home .agenda-warning")?.textContent).toContain("Google");
    expect(document.querySelectorAll(".home .agenda-item")).toHaveLength(1);
    await click(".home .agenda-more button");
    expect(document.querySelectorAll(".home .agenda-item")).toHaveLength(2);
    await click(".home .agenda-item + .agenda-item");
    expect(resolved).toEqual([{event,start:items[1]!.start}]);
    expect(document.querySelector<HTMLInputElement>(".meeting-title")?.value).toBe("linked");
    expect(document.querySelector(".meeting-preview .actions")?.textContent).toContain("チャット");
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"meeting",id:"linked"}}));await settle();
    expect(resolved).toHaveLength(1);
  } finally {view.dispose();}
});

test("Solid settings preserve missing applications through retries and reset meeting link choices together",async()=>{
  let preferences={...defaultPreferences,meetingLinkGoogleMeet:"application:test.meet"},attempt=0;
  const view=mainHarness({
    settings:async()=>({preferences,version:"test"}),configure:async input=>{preferences=input.preferences;},
    meetingApplications:async()=>{
      if (!attempt++) throw Error("offline");
      return [{id:"test.browser",name:"Browser"},{id:"test.zoom",name:"Zoom",service:"zoom"}];
    },
  });
  const {document,window,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(8);};
  try {
    await settle();await click('.window-navigation [aria-label="設定"]');await click("[data-page=meetingLinks]");
    expect(document.querySelector(".meeting-links [role=alert]")).not.toBeNull();
    await click(".link-actions button");
    expect(document.querySelector(".link-missing")?.textContent).toContain("見つかりません");
    expect(document.querySelector('select[name=meetingLinkGoogleMeet] option[value="application:test.zoom"]')).toBeNull();
    const common=document.querySelector<HTMLSelectElement>("[name=meetingLinkDefault]")!;
    common.value="application:test.browser";common.dispatchEvent(new window.Event("change",{bubbles:true}));await settle(8);
    expect(preferences.meetingLinkGoogleMeet).toBe("application:test.meet");
    expect(document.querySelector(".link-missing")?.textContent).toContain("Browser");
    await click(".link-actions button:last-child");
    expect(preferences).toMatchObject({meetingLinkDefault:"system",meetingLinkGoogleMeet:"inherit"});
    expect(document.querySelector(".link-missing")).toBeNull();
  } finally {view.dispose();}
});

test("Solid calendar keeps failed reservations off, confirms sharing before joining and preserves saved attendees offline",async()=>{
  const occurrence={event:"event",start:Date.now()+60000};
  const event={...occurrence,end:occurrence.start+3600000,title:"weekly",series:"",url:"",participants:"",invited:1};
  const plan={capture:"window",liveCanvas:true,analyzeCaptures:true} as const;
  const joined:Parameters<MainAPI["joinAndRecord"]>[0][]=[];
  let offline=false,reserved=false,linked=true,loads=0,attempts=0;
  const stored=()=>({...detail("saved"),metadata:{event:linked ? event : undefined,participants:"",favorite:false,trashed:false,projectId:null}});
  const view=mainHarness({
    overview:async()=>({...projectOverview([]),calendarEnabled:true,joinPlan:plan}),
    upcoming:async()=>{
      if (offline) throw Error("offline");
      return {events:[{...event,host:"meet.google.com",autoRecord:reserved}],missing:[]};
    },
    draft:async()=>stored(),meeting:async()=>stored(),
    autoRecord:async input=>{if (!attempts++) throw Error("offline");reserved=input.enabled;},
    joinAndRecord:async input=>{joined.push(input);return "saved";},
    linkedAttendees:async()=>{loads++;return [{email:"person@example.org"}];},
    unlinkEvent:async()=>{linked=false;view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"meeting",id:"saved"}}));},
  });
  const {document,changes,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(6);};
  const toggle=".event-reservation input";
  try {
    await settle();await click(".home .agenda-more button");await click(".home .agenda-item");
    expect(document.querySelector(".linked-event .join")?.textContent).toContain("撮影画像を AI に送信");
    await click(toggle);
    expect(document.querySelector(".linked-event [role=alert]")?.textContent).toContain("offline");
    expect(document.querySelector<HTMLInputElement>(toggle)!.checked).toBe(false);
    await click(toggle);
    expect(document.querySelector<HTMLInputElement>(toggle)!.checked).toBe(true);
    await click(toggle);
    expect(reserved).toBe(false);
    await click(".linked-event .join");
    expect(joined).toEqual([{...occurrence,plan,id:"saved",host:"meet.google.com"}]);
    offline=true;changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"calendar"}}));await settle();
    expect(document.querySelector(".linked-event .join")).toBeNull();
    expect(document.querySelector(".linked-event strong")?.textContent).toBe("weekly");
    expect(loads).toBe(0);
    await click(".linked-attendees button");
    expect(document.querySelector(".invitee-list")?.textContent).toContain("person@example.org");
    await click(".linked-event .actions .quiet");
    expect(document.querySelector(".linked-event")).toBeNull();
    expect(document.querySelector<HTMLInputElement>(".meeting-title")?.value).toBe("saved");
  } finally {view.dispose();}
});

test("Solid calendar links an existing meeting only after confirmation and retries a conflict without creating a draft",async()=>{
  const item={event:"occ",start:Date.now()+60000,end:Date.now()+120000,title:"予定",series:"",url:"",participants:"",autoRecord:false};
  const calls:Parameters<MainAPI["eventMeeting"]>[0][]=[];
  const view=mainHarness({
    overview:async()=>({...projectOverview([]),calendarEnabled:true}),
    upcoming:async()=>({events:[item],missing:[]}),
    meeting:async({id})=>({...detail(id),metadata:{favorite:false,trashed:false,participants:"",projectId:null,event:calls.length===2 ? item : undefined}}),
    eventMeeting:async input=>{calls.push(input);if (calls.length===1) throw Error("conflict");return input.id!;},
    draft:async()=>{throw Error("unexpected draft");},
  });
  const {document,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(6);};
  const dialog=".event-sheet[open]";
  try {
    await settle(10);await click(".meeting-row button.row");
    await click(".meeting-preview .link-meeting");
    await click(dialog+" .agenda-item");
    await click(dialog+" .event-actions button");
    expect(calls).toHaveLength(0);
    await click(dialog+" .agenda-item");
    await click(dialog+" .primary");
    expect(document.querySelector(dialog+" [role=alert]")?.textContent).toContain("conflict");
    await click(dialog+" .primary");
    expect(calls).toEqual(Array(2).fill({id:"a",event:item.event,start:item.start}));
    expect(document.querySelector(dialog)).toBeNull();
    expect(document.querySelector(".linked-event strong")?.textContent).toBe("予定");
  } finally {view.dispose();}
});

function settingsHarness(overrides:Partial<MainAPI>={},initial:Partial<typeof defaultPreferences>={}) {
  let preferences={...defaultPreferences,...initial};
  const view=mainHarness({
    settings:async()=>({preferences,version:"test"}),configure:async input=>{preferences=input.preferences;},...overrides,
  });
  const {document,window,settle}=view;
  const click=async(selector:string)=>{document.querySelector<HTMLButtonElement>(selector)!.click();await settle(8);};
  const select=async(selector:string,value:string)=>{
    const field=document.querySelector<HTMLSelectElement>(selector)!;
    field.value=value;field.dispatchEvent(new window.Event("change",{bubbles:true}));await settle(8);
  };
  const open=async(page:string)=>{await settle();await click('.window-navigation [aria-label="設定"]');await category(page);};
  async function category(page:string) {
    if (!document.querySelector(".settings-pages nav [data-page="+page+"]")) await click(".settings-pages nav [data-page=recording]");
    await click("[data-page="+page+"]");
  }
  return {...view,click,select,open,category,saved:()=>preferences};
}

test("Solid recording settings keep disconnected inputs and fixed locales, retry discovery and protect the final language",async()=>{
  let reads=0;
  const view=settingsHarness({
    microphones:async()=>[{id:"new",name:"New"}],
    speechCatalog:async()=>{
      if (++reads===1) throw Error("offline");
      return {locales:["ja-JP","en-US","fr-FR","it-IT"],detectable:["ja-JP","en-US"],choices:[],verified:true};
    },
  },{locale:"de-DE",microphone:"old",liveCanvas:true});
  const {click,document,window,settle,select,saved}=view;
  const value=(selector:string)=>document.querySelector<HTMLSelectElement>(selector)?.value;
  try {
    await view.open("recording");
    expect(value("select[name=microphone]")).toBe("old");
    expect(document.querySelector('[data-setting="workspace.liveTranscriptDraft"]')).toBeNull();
    const timeout=document.querySelector('[data-setting="meetings.stallTimeout"] select')!;
    expect(document.getElementById(timeout.getAttribute("aria-describedby")!)?.textContent).toContain("「文字起こし」");
    await click(".recognition-warning button");
    expect(value(".recognition-language select")).toBe("de-DE");
    await select("select[name=microphone]","new");
    await select("select[name=source]","system");
    expect(document.querySelector("select[name=microphone]")).toBeNull();
    await select("select[name=source]","both");
    expect(value("select[name=microphone]")).toBe("new");
    await click(".recognition-heading");
    await click("[data-language=en]");
    expect(document.querySelector<HTMLButtonElement>("[data-language=ja]")?.disabled).toBe(true);
    const input=document.querySelector<HTMLInputElement>(".recognition-search input")!;
    input.value="ＩＴ-ＩＴ";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    expect(document.querySelectorAll(".recognition-options button")).toHaveLength(1);
    await click("[data-language=it]");
    await select(".recognition-language select","it-IT");
    input.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Escape",cancelable:true,bubbles:true}));await settle();
    await click("[data-language=ja]");
    await click(".recognition-auto input");
    expect(document.querySelector(".recognition-language [role=alert]")?.textContent).toContain("候補の言語がこの Mac にありません");
    expect(saved()).toMatchObject({microphone:"new",source:"both",locale:"it-IT",recognition:{automatic:true,selected:["it-IT"]}});
    await click(".recognition-footer button");
    expect(saved().recognition.selected).toEqual(["ja-JP","en-US"]);
    expect(value(".recognition-language select")).toBe("it-IT");
  } finally {view.dispose();}
});

test("Solid recording settings keep quality while PNG is selected and retain the automatic capture choices",async()=>{
  const view=settingsHarness();
  const {document,click,select,saved}=view;
  try {
    await view.open("screenshots");
    await select('[data-setting="meetings.screenshotInterval"] select',"30");
    await click("[name=screenshotWindow]");
    const quality='[data-setting="meetings.screenshotQuality"] select';
    await select(quality,"90");
    await select('[data-setting="meetings.screenshotFormat"] select',"png");
    expect(document.querySelector<HTMLSelectElement>(quality)?.disabled).toBe(true);
    await click("[data-page=general]");await view.category("screenshots");
    expect(saved()).toMatchObject({screenshotWindow:true,screenshotInterval:30,screenshotQuality:90,screenshotFormat:"png"});
    expect(document.querySelector<HTMLSelectElement>(quality)?.value).toBe("90");
  } finally {view.dispose();}
});

test("Solid subtitles discard late checks and preserve an independently selected translation target while off",async()=>{
  const stale=Promise.withResolvers<{speech:"installed"}>();
  const calls:Parameters<MainAPI["captionLanguages"]>[0][]=[];
  const view=settingsHarness({
    speechCatalog:async()=>({locales:["ja-JP","en-US","fr-FR"],detectable:[],verified:true,choices:[]}),
    captionLanguages:async input=>{
      calls.push(input);
      if (calls.length===1) return stale.promise;
      if (calls.length===3) throw Error("offline");
      return {speech:"installed",translation:"missing"};
    },
  });
  const {document,click,select,saved,settle}=view;
  const target='[data-setting="meetings.subtitleTranslationLanguage"] select';
  const toggle='[data-setting="meetings.subtitleTranslation"] input';
  const hint=()=>document.querySelector(".caption-readiness small")?.textContent;
  try {
    await view.open("subtitles");await settle(225);
    await click(toggle);
    await select(target,"fr-FR");
    await click(".subtitle-count button:nth-child(2)");
    await settle(230);
    expect(calls).toEqual([{locale:"ja-JP",target:undefined},{locale:"ja-JP",target:"fr-FR"}]);
    stale.resolve({speech:"installed"});await settle();
    expect(hint()).toContain("原文のみ");
    await select(target,"ja-JP");await settle(220);
    expect(hint()).toContain("確認できません");
    await click(".caption-readiness button");await settle(220);
    expect(hint()).toContain("原文だけ");
    await click(toggle);
    await select(target,"fr-FR");
    await click("[data-page=general]");
    await settle(240);
    expect(calls).toHaveLength(4);
    expect(saved()).toMatchObject({live:false,translateCaptions:false,translateTo:"fr-FR",subtitleSegments:2,locale:"ja-JP"});
  } finally {view.dispose();}
});

test("Solid auto captions distinguish both installed Chinese scripts and switch audio sources",async()=>{
  const locales=["zh-CN","zh-TW"];
  const view=settingsHarness({speechCatalog:async()=>({locales,detectable:locales,verified:true,choices:[]}),
    captionLanguages:async()=>({speech:"installed"})},
    {subtitleLocale:"auto",subtitleSource:"system",recognition:{automatic:true,scope:"selected",selected:locales}});
  try {
    await view.open("subtitles");
    const names=new Intl.DisplayNames("ja",{type:"language"});
    const labels=[...view.document.querySelectorAll(".caption-readiness strong")].map(item=>item.textContent);
    expect(labels).toEqual(["zh-Hans","zh-Hant"].map(code=>names.of(code)!));
    await view.click('[data-setting="meetings.subtitleSource"] input');
    expect(view.saved().subtitleSource).toBe("both");
    await view.click('[name="includeMacAudio"]');
    expect(view.saved().subtitleSource).toBe("mic");
  } finally {view.dispose();}
});

test("Solid microphone test releases pending starts on navigation and never changes the recording input",async()=>{
  const starts:Parameters<MainAPI["startMicrophoneTest"]>[0][]=[],stops:string[]=[];
  const first=Promise.withResolvers<void>();
  let reads=0;
  const view=settingsHarness({
    microphones:async()=>[{id:"external",name:"External"}],
    startMicrophoneTest:async input=>{starts.push(input);if (starts.length===1) await first.promise;},
    stopMicrophoneTest:async({id})=>{stops.push(id);},
    microphoneTestStatus:async()=>{reads++;return {remaining:20,input:{sampleRate:48000,levels:[24,51],buffers:2},text:"test only"};},
  });
  const {click,document,settle,select,saved}=view;
  try {
    await view.open("recording");await click(".mic-test > button");
    await select(".mic-test select","external");
    await click(".mic-test-action");
    expect(starts[0]).toMatchObject({locale:"ja-JP",microphone:"external"});
    expect(saved().microphone).toBe("");
    await click("[data-page=general]");
    first.resolve();await settle();
    expect(stops).toEqual([starts[0]!.id]);
    expect(reads).toBe(0);
    await click("[data-page=recording]");await click(".mic-test > button");
    await click(".mic-test-action");
    expect(document.querySelector(".mic-test-text")?.textContent).toBe("test only");
    expect(document.querySelectorAll(".mic-test meter")).toHaveLength(3);
    await click(".mic-test-action");
    await settle(150);
    expect(stops).toEqual(starts.map(item=>item.id));
    expect(reads).toBe(1);
    await click(".clear-test");
    expect(document.querySelector(".mic-test-text")).toBeNull();
  } finally {first.resolve();view.dispose();}
});

test("Solid microphone test clears the readout on recording and ignores a late response",async()=>{
  const late=Promise.withResolvers<{remaining:number;text:string}>();
  let recording=false,stops=0;
  const view=settingsHarness({
    activity:async()=>({summaries:[],titles:{},job:recording ? {meeting:"a",recording:"run",phase:"recording"}:undefined}),
    microphoneTestStatus:()=>late.promise,stopMicrophoneTest:async()=>{stops++;},
  });
  const {changes,document,settle,click}=view;
  try {
    await view.open("recording");await click(".mic-test > button");await click(".mic-test-action");
    recording=true;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"recordings",id:"a"}}));await settle();
    late.resolve({remaining:10,text:"private"});await settle();
    expect(stops).toBe(1);
    expect(document.querySelector(".mic-test-text")).toBeNull();
    expect(document.querySelector<HTMLButtonElement>(".mic-test-action")?.disabled).toBe(true);
  } finally {view.dispose();}
});

test("Solid permissions check only the selected sources as required and never prompt on focus",async()=>{
  const access={microphone:"notDetermined",systemAudio:"requiresReview",screen:"restricted",calendar:"granted"} as const;
  const pending=Promise.withResolvers<Awaited<ReturnType<MainAPI["permissions"]>>>();
  let reads=0;
  const prompts:string[]=[],panes:string[]=[];
  const view=settingsHarness({
    permissions:async()=>{reads++;return access;},
    requestPermission:async({pane})=>{prompts.push(pane);return pending.promise;},
    openPrivacy:async({pane})=>{panes.push(pane);},
  },{source:"system"});
  const {document,click,settle,window}=view;
  try {
    await view.open("permissions");
    expect(document.querySelectorAll("[data-required] .permission-row")).toHaveLength(1);
    expect(document.querySelector("[data-required] [data-permission=systemAudio]")).not.toBeNull();
    expect(prompts).toEqual([]);
    await click("[data-permission=microphone] button");
    window.dispatchEvent(new window.Event("focus"));await settle();
    expect(reads).toBe(1);
    pending.resolve({...access,microphone:"denied"});await settle();
    await click("[data-permission=microphone] button");
    expect(panes).toEqual(["microphone"]);
    window.dispatchEvent(new window.Event("focus"));await settle();
    expect(reads).toBe(2);
    expect(prompts).toEqual(["microphone"]);
  } finally {view.dispose();}
});

const settingsModels:MainAPI["settingsModels"]=async()=>({models:[
  {provider:"fixture",model:"primary",levels:["low","high"]},{provider:"fixture",model:"second",vision:true},
  {provider:"fixture",model:"hidden"},{provider:"fixture",model:"chat"},
]});

test("Solid summary settings isolate models, filter fallback and vision, and clear dependent choices",async()=>{
  let loads=0;
  const view=settingsHarness({settingsModels:async input=>{
    if (!loads++) throw Error("offline");
    expect(input.refresh).toBe(true);
    return settingsModels(input);
  }},{provider:"fixture",model:"chat",chatThinking:"low",modelVisibility:{"fixture/hidden":false},
    summaryProvider:"fixture",summaryModel:"hidden",imageProvider:"fixture",imageModel:"second",liveCanvas:true});
  const {document,click,window,open,settle,saved,select}=view;
  const field=(key:string)=>`[data-setting="summary.${key}"]`;
  async function choices(key:string) {
    const panel=document.querySelector(field(key)+" .chat-model-popup")!;
    Object.assign(panel,{hidePopover(){}});
    panel.dispatchEvent(Object.assign(new window.Event("toggle"),{newState:"open"}));await settle();
    return Array.from(panel.querySelectorAll(".model-option"),item=>item.getAttribute("aria-description"));
  }
  try {
    await open("generation");
    expect(document.querySelector(".settings [role=alert]")?.textContent).toContain("offline");
    await click(".settings [role=alert] button");
    expect(document.querySelector(field("model"))?.textContent).toContain("選択は維持");
    expect(await choices("model")).toEqual(["fixture / primary","fixture / second","fixture / chat"]);
    await click(field("model")+" .model-option");
    await select(field("reasoningEffort")+" select","high");
    expect(await choices("fallbackModel")).toEqual(["fixture / second","fixture / chat"]);
    await click(field("fallbackModel")+" .model-option");
    await click(field("afterTranscription")+" input");
    await select(field("style")+" select","eventTimeline");
    expect(saved()).toMatchObject({summaryModel:"primary",summaryFallbackModel:"second",summaryThinking:"high",
      model:"chat",chatThinking:"low",autoSummary:true,detail:"eventTimeline"});
    await click("[data-page=vision]");
    expect(await choices("imageModel")).toEqual(["fixture / second"]);
    await click(field("imageModel")+" .model-default");
    expect(saved()).toMatchObject({liveCanvas:false,imageModel:"",summaryModel:"primary"});
    await view.category("generation");
    expect(document.querySelector<HTMLSelectElement>(field("reasoningEffort")+" select")?.value).toBe("high");
    expect(document.querySelector<HTMLSelectElement>(field("style")+" select")?.value).toBe("eventTimeline");
    await choices("model");await click(field("model")+" .model-default");
    expect(saved()).toMatchObject({summaryModel:"",summaryFallbackModel:"",summaryThinking:"",autoSummary:false,model:"chat",chatThinking:"low"});
  } finally {view.dispose();}
});

test("Solid Drive opt-in keeps the saved account on failure and ignores cancelled login replies",async()=>{
  let preferences={...defaultPreferences,summaryDriveEmail:"old@example.org"};
  const login=Promise.withResolvers<string>();
  let attempts=0,cancelled=0;
  const view=settingsHarness({
    settings:async()=>({preferences,version:"test"}),
    summaryDriveAccount:async input=>input.loginUntil ? login.promise : "new@example.org",
    cancelSummaryDriveLogin:async()=>{cancelled++;},
    setSummaryDrive:async({email,previous})=>{
      expect(previous).toBe(preferences.summaryDriveEmail);
      if (!attempts++) throw Error("failed save");
      preferences={...preferences,summaryDriveEmail:email};
      return email;
    },
  });
  const {document,click,open,settle}=view;
  const field='[data-setting="summary.autoDrive"] input';
  const enabled=()=>document.querySelector<HTMLInputElement>(field)!.checked;
  const action='[data-setting="summary.autoDrive"] + div .actions button';
  try {
    await open("generation");
    expect(document.querySelector(".settings")?.textContent).toContain("自動保存を停止");
    await click(action);await click(action);
    login.resolve("late@example.org");await settle();
    expect(cancelled).toBe(1);
    expect(document.querySelector(".settings")?.textContent).not.toContain("late@example.org");
    await click(field);
    expect(enabled()).toBe(true);
    expect(document.querySelector(".settings [role=alert]")?.textContent).toContain("failed save");
    await click(field);
    expect(enabled()).toBe(false);
    expect(document.querySelector<HTMLInputElement>(field)!.disabled).toBe(true);
    await click(action+":last-child");await click(field);
    expect(preferences.summaryDriveEmail).toBe("new@example.org");
    expect(enabled()).toBe(true);
  } finally {view.dispose();}
});

test("Solid profile picker receives the latest draft and cancel and managed restore retain it",async()=>{
  let preferences=defaultPreferences,attempts=0;
  const view=settingsHarness({
    settings:async()=>({preferences,version:"test"}),configure:async input=>{preferences=input.preferences;},
    switchProfile:async({source,draft})=>{
      expect(draft).toBe("自己紹介");
      if (!attempts++) return null;
      const selected={profile:draft,profilePath:source==="file" ? "/test/profile.txt" : ""};
      preferences={...preferences,...selected};
      return selected;
    },
  });
  const {document,click,open,settle,window}=view;
  const selector='[data-setting="agents.profilePath"]';
  const button='[data-category=profile] .actions button';
  try {
    await open("profile");
    const text=document.querySelector<HTMLTextAreaElement>(selector+" textarea")!;
    text.value="自己紹介";text.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    await click(button);
    expect(text.value).toBe("自己紹介");
    await click(button);
    expect(document.querySelector<HTMLInputElement>(selector+" input[readonly]")?.value).toBe("/test/profile.txt");
    await click(button);
    expect(document.querySelector<HTMLTextAreaElement>(selector+" textarea")?.value).toBe("自己紹介");
    await view.category("workspace");
    const language=document.querySelector<HTMLInputElement>('[data-setting="workspace.outputLanguage"] input')!;
    language.value="英語";language.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    await click(".settings-dialog > .session button");
    expect(preferences).toMatchObject({profilePath:"",profile:"自己紹介",language:"英語"});
  } finally {view.dispose();}
});

test("Solid chat settings keep Pi intake effort independent of manual tasks and summary",async()=>{
  const view=settingsHarness({
    settingsModels:async input=>({models:[{provider:"Codex",model:"manual"},...(await settingsModels(input)).models]}),
  },{summaryProvider:"fixture",summaryModel:"primary",summaryThinking:"high"});
  const {document,window,click,open,settle,select,saved}=view;
  const choose=async(key:string)=>{
    const panel=document.querySelector('[data-setting="agents.'+key+'"] .chat-model-popup')!;
    Object.assign(panel,{hidePopover(){}});
    panel.dispatchEvent(Object.assign(new window.Event("toggle"),{newState:"open"}));await settle();
    await click('[data-setting="agents.'+key+'"] .model-option');
  };
  try {
    await open("chat");
    await choose("taskModel");await choose("intakeModel");
    await select('[data-setting="agents.intakeEffort"] select',"low");
    await select('[data-setting="agents.deliveryMode"] select',"steer");
    await click('[data-setting="agents.continueAfterRestart"] input');
    await click('[data-setting="agents.autoReviewModel"] button');
    await click('.editor-dialog .editor-dialog-title button');
    expect(document.querySelector(".settings-dialog[open]")).not.toBeNull();
    expect(saved()).toMatchObject({taskProvider:"Codex",taskModel:"manual",intakeModel:"primary",intakeThinking:"low",
      summaryThinking:"high",followUp:"steer",continueAfterRestart:false,model:""});
    await click('[data-setting="agents.intakeModel"] .model-default');
    expect(saved()).toMatchObject({intakeProvider:"",intakeModel:"",intakeThinking:"",taskModel:"manual",summaryThinking:"high"});
  } finally {view.dispose();}
});

test("Solid chat file settings report failed grants and restore the saved permission before retry or removal",async()=>{
  const file={id:"11111111",path:"/test/file.md",working:false,directory:false,permission:"read" as const};
  let loads=0,changes=0;
  const view=settingsHarness({
    chatFileLocations:async()=>{if (!loads++) throw Error("offline");return [];},
    chooseChatLocation:async({working})=>{expect(working).toBe(false);return [file];},
    changeChatLocation:async({id,permission})=>{
      expect(id).toBe(file.id);
      if (!changes++) throw Error("denied");
      return permission==="remove" ? [] : [{...file,permission}];
    },
  });
  const {document,click,open,select}=view;
  const access=".chat-files .location-controls select";
  const permission=()=>document.querySelector<HTMLSelectElement>(access)?.value;
  try {
    await open("chat");
    await click(".chat-files > button");
    await click('[data-setting="agents.fileAccess"] > button');
    expect(permission()).toBe("read");
    await select(access,"write");
    expect(document.querySelector(".chat-files [role=alert]")?.textContent).toBe("denied");
    expect(permission()).toBe("read");
    await select(access,"write");expect(permission()).toBe("write");
    await click(".chat-files .location-controls button");expect(permission()).toBeUndefined();
  } finally {view.dispose();}
});

test("Solid settings preserve an unavailable effort when the catalog arrives late and ignore stale account responses",async()=>{
  const first=Promise.withResolvers<Awaited<ReturnType<MainAPI["settingsModels"]>>>();
  let loads=0;
  const view=settingsHarness({settingsModels:async input=>!loads++ ? first.promise : settingsModels(input)},
    {summaryProvider:"fixture",summaryModel:"primary",summaryThinking:"high"});
  const {open,changes,document,settle,saved}=view;
  const effort=()=>document.querySelector<HTMLSelectElement>('[data-setting="summary.reasoningEffort"] select');
  try {
    await open("generation");
    expect(effort()?.value).toBe("high");
    expect(effort()?.selectedOptions[0]?.disabled).toBe(true);
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences",providerAccounts:true}}));
    await settle();
    first.resolve({models:[]});await settle();
    expect(effort()?.value).toBe("high");
    expect(effort()?.selectedOptions[0]?.disabled).toBe(false);
    expect(saved().summaryThinking).toBe("high");
  } finally {view.dispose();}
});

const verifiedBackup={ticket:"reviewed",id:"local",count:2,projects:1,images:3,summaries:2,transcripts:2,canKeep:true,projectConflict:false};

test("Solid local backup works offline, cancels previews and keeps conflicting archives without restoring them",async()=>{
  const saved:string[]=[],events:string[]=[];
  let conflict=false;
  const view=settingsHarness({
    storageAccounts:async()=>{throw Error("storage offline");},
    googleStatus:async()=>{throw Error("drive offline");},
    backups:async()=>[...saved],backup:async()=>{saved.push("local");return "local";},
    inspectBackup:async input=>({...verifiedBackup,projectConflict:conflict,canKeep:!input.localId}),
    cancelBackup:async()=>{events.push("cancel");},
    importBackup:async({ticket})=>{events.push("restore:"+ticket);return 2;},
    keepBackup:async({ticket})=>{events.push("keep:"+ticket);},
    exportBackup:async({id})=>{events.push("export:"+id);return true;},
    trashBackup:async({id})=>{events.push("trash:"+id);saved.pop();},
  });
  const {document,open,click}=view;
  try {
    await open("backup");
    expect(document.querySelector(".backup-settings")?.textContent).toContain("drive offline");
    await click(".backup-controls button.primary");
    await click(".backup-row button:last-child");
    expect(document.querySelector(".backup-review[open] dd")?.textContent).toBe("2");
    expect(events).toBeEmpty();
    await click(".backup-review button");
    await click(".backup-row button:last-child");
    await click(".backup-review button.primary");
    expect(events).toEqual(["cancel","restore:reviewed"]);
    conflict=true;
    await click(".backup-controls > .actions button:last-child");
    expect(document.querySelector<HTMLButtonElement>(".backup-review .primary")?.disabled).toBe(true);
    await click(".backup-review button:nth-child(2)");
    await click(".backup-name");
    await click(".backup-options .actions > button");
    await click(".backup-options dialog[open] button:first-child");
    expect(events).toEqual(["cancel","restore:reviewed","keep:reviewed"]);
    await click(".backup-options .actions > button");
    await click(".backup-options dialog[open] button:last-child");
    await click(".backup-options > .actions > button:nth-last-child(2)");
    await click(".backup-options dialog[open] button:last-child");
    expect(events.slice(-2)).toEqual(["export:local","trash:local"]);
    expect(document.querySelector(".backup-row")).toBeNull();
  } finally {view.dispose();}
});

test("Solid backup cancels stale listings and requires a separate confirmation for every remote copy and removal",async()=>{
  const listing=Promise.withResolvers<{id:string;name:string}[]>();
  const calls:string[]=[];
  let attempts=0;
  const view=settingsHarness({
    googleStatus:async()=>({configured:true,calendar:false,drive:true,email:"target@example.org"}),
    backups:async()=>["local"],remoteBackups:async()=>!attempts++ ? listing.promise : [{id:"id",name:"remote"}],
    cancelBackup:async()=>{calls.push("cancel");},
    uploadBackup:async input=>{calls.push("send:"+input.localId+":"+input.location);},
    removeRemoteBackup:async({id})=>{calls.push("remove:"+id);},
  });
  const {document,open,click,select,settle,saved}=view;
  try {
    await open("backup");
    await click(".backup-name");
    await select(".backup-send select","drive");
    await click(".backup-send > button");
    expect(document.querySelector(".backup-send dialog[open]")?.textContent).toContain("target@example.org");
    expect(calls).toBeEmpty();
    await click(".backup-send dialog button:last-child");
    await select(".backup-destination select","drive");
    expect(saved().backupLocation).toBe("drive");
    await click(".backup-settings [role=status] button");
    listing.resolve([{id:"stale",name:"old"}]);await settle();
    expect(document.querySelector(".backup-row")).toBeNull();
    await click(".backup-heading button");
    expect(document.querySelector(".backup-name")?.textContent).toBe("remote");
    await click(".backup-name");
    await click(".backup-options > .actions > button");
    expect(calls).toEqual(["send:local:drive","cancel"]);
    await click(".backup-options dialog[open] button:last-child");
    expect(calls.at(-1)).toBe("remove:id");
  } finally {view.dispose();}
});

test("Solid storage validates namespaces, locks navigation during login and reloads the durable destination on unlink",async()=>{
  const host="example.cloud.databricks.com";
  const key=`volume:${host}:${crypto.randomUUID()}` as const;
  const signIn=Promise.withResolvers<void>();
  let volume=false,cancelled=0,attempts=0,preferences=defaultPreferences;
  const view=settingsHarness({
    settings:async()=>({preferences,version:"test"}),configure:async input=>{preferences=input.preferences;},
    storageAccounts:async()=>[{host,volume:volume ? {key,owner:"user",userId:"123",namespace:"cat.schema"} : undefined}],
    changeVolume:async input=>{
      expect(input.previous).toBe(volume ? key : null);
      if (!attempts++) return signIn.promise;
      volume=!!input.namespace;
      if (!volume) preferences={...preferences,backupLocation:"mac"};
    },
    cancelVolumeSignIn:async()=>{cancelled++;signIn.reject(Error("cancelled"));},
  });
  const {document,open,click,select,window,settle}=view;
  const type=async(text:string)=>{
    const field=document.querySelector<HTMLInputElement>(".volume-editor input")!;
    field.value=text;field.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
  };
  try {
    await open("storage");
    await click(".storage-heading + ul .storage-row button");
    await type("cat./schema");
    expect(document.querySelector<HTMLButtonElement>(".volume-editor .primary")!.disabled).toBe(true);
    await type("cat.schema");await click(".volume-editor .primary");
    expect(document.querySelector<HTMLButtonElement>("[data-page=backup]")!.disabled).toBe(true);
    await click(".storage-settings [role=status] button");
    expect(cancelled).toBe(1);
    await type("cat.schema");await click(".volume-editor .primary");
    expect(document.querySelector(".storage-settings")?.textContent).toContain("/Volumes/cat/schema/user_data_123/backup");
    await click(".storage-settings .storage-row button");
    await select(".backup-destination select",key);
    expect(preferences.backupLocation).toBe(key);
    await click(".backup-target button");
    await click(".storage-heading + ul .storage-row button");
    await click(".volume-editor .actions > button");
    await click(".volume-editor dialog[open] button:last-child");
    await click(".storage-settings .storage-row button");
    expect(document.querySelector<HTMLSelectElement>(".backup-destination select")?.value).toBe("mac");
    expect(volume).toBe(false);
  } finally {view.dispose();}
});

test("Solid provider visibility scopes search and bulk actions to the account, retains selections and protects the last gateway model",async()=>{
  const host="demo.cloud.databricks.com";
  let preferences={...defaultPreferences,summaryProvider:"fixture",summaryModel:"primary"};
  let attempts=0;
  const view=settingsHarness({
    settings:async()=>({preferences,version:"test"}),
    settingsModels:async()=>({models:[{provider:"fixture",model:"primary"},{provider:"fixture",model:"other"},
      {provider:host,model:"required"}],keyProviders:[{provider:"fixture",saved:true}]}),
    gateways:async()=>[{host,services:[]}],
    setProviderPreference:async({key,value,previous})=>{
      expect(key).toBe("modelVisibility");expect(previous).toEqual(preferences.modelVisibility);
      if (!attempts++) throw Error("save failed");
      preferences={...preferences,modelVisibility:value};
      return value;
    },
  });
  const {open,document,window,click,settle}=view;
  const toggle=".visibility-option input";
  const checked=()=>document.querySelector<HTMLInputElement>(toggle)?.checked;
  try {
    await open("providers");
    expect(document.querySelectorAll(toggle).length).toBe(2);
    await click(toggle);
    expect(checked()).toBe(true);
    expect(document.querySelector(".settings-actions [role=alert]")?.textContent).toContain("save failed");
    const query=document.querySelector<HTMLInputElement>(".visibility-search input")!;
    query.value="primary";query.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    await click(".visibility-actions > button:nth-of-type(2)");
    expect(checked()).toBe(false);
    expect(preferences).toMatchObject({modelVisibility:{"fixture/primary":false},summaryModel:"primary"});
    await click(".visibility-actions > button:last-child");
    await click(".model-visibility .model-star");
    expect(document.querySelector('.model-visibility .model-star[aria-pressed=true]')).toBeTruthy();
    await click(".ai-picker button:last-child");
    expect(document.querySelector<HTMLInputElement>(toggle)?.disabled).toBe(true);
    await view.category("generation");
    expect(document.querySelector('[data-setting="summary.model"]')?.textContent).toContain("選択は維持");
  } finally {view.dispose();}
});

test("Solid provider login cancellation and failed model sync never repeat a successful login",async()=>{
  const host="demo.cloud.databricks.com";
  const login=Promise.withResolvers<void>();
  const calls:string[]=[];
  let connected=false,retry=false;
  const view=settingsHarness({
    settingsModels:async()=>({models:[],keyProviders:[]}),
    signIn:async({provider})=>{calls.push(provider);return login.promise;},
    cancelSignIn:async()=>{calls.push("cancel");login.reject(Error("cancelled"));},
    connections:async input=>{
      if (input.action!=="read") calls.push(input.action);
      if (input.action==="login") {expect(input.host).toBe(host);connected=true;}
      if (input.action==="syncModels" && !retry) {retry=true;throw Error("offline");}
      if (input.action==="logout") connected=false;
      return {accounts:connected ? [host] : [],models:[],servers:[],linked:false,link:"",unavailable:{}};
    },
  });
  const {open,document,window,click,settle}=view;
  Object.assign(window.HTMLElement.prototype,{hidePopover(){}});
  try {
    await open("providers");
    await click(".ai-list button");
    await click(".ai-accounts [role=status] button");
    expect(calls).toEqual(["openai-codex","cancel"]);
    expect(document.querySelector(".ai-accounts [role=alert]")).toBeNull();
    await click(".ai-list .ai-row:nth-of-type(3)");
    const input=document.querySelector<HTMLInputElement>(".ai-address input")!;
    input.value="not-a-url";input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    await click(".ai-address button");
    expect(document.querySelector(".ai-address [role=alert]")).toBeTruthy();
    input.value="https://"+host;input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
    await click(".ai-address button");
    await click(".ai-accounts [role=alert] button");
    expect(calls.slice(2)).toEqual(["login","syncModels","syncModels"]);
    await click(".ai-menu button.disconnect");
    await click(".ai-confirm[open] button:first-child");
    expect(connected).toBe(true);
    await click(".ai-menu button.disconnect");
    await click(".ai-confirm[open] button.disconnect");
    expect(connected).toBe(false);
    expect(document.querySelector(".ai-list")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid provider key editor isolates providers, confirms deletion and disables writes on a missing keychain snapshot",async()=>{
  let stored=false,unavailable=false;
  const changes:string[]=[];
  const view=settingsHarness({
    settingsModels:async()=>({models:[],keyProviders:unavailable ? undefined : [{provider:"alpha",saved:stored},{provider:"beta",saved:false}]}),
    changeModelKey:async({provider,key})=>{changes.push(provider);stored=key!==null;},
  });
  const {open,click,select,document,window,settle}=view;
  const editor=".model-key-input input";
  const enter=async()=>{
    const field=document.querySelector<HTMLInputElement>(editor)!;
    field.value="fixture";field.dispatchEvent(new window.Event("input",{bubbles:true}));await settle();
  };
  try {
    await open("providers");
    await click(".model-keys > button");await select(".model-key-editor select","beta");await enter();
    await select(".model-key-editor select","alpha");
    expect(document.querySelector<HTMLInputElement>(editor)?.value).toBe("");
    await enter();await click(".model-key-input button");
    expect(changes).toEqual(["alpha"]);
    await click(".ai-panel .model-keys > button");
    await click(".model-key-saved > button");
    expect(stored).toBe(true);
    await click(".model-key-saved dialog[open] button:last-child");
    expect(stored).toBe(false);
    expect(changes).toEqual(["alpha","alpha"]);
    unavailable=true;
    view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"preferences",providerAccounts:true}}));await settle();
    expect(document.querySelector(".settings [role=alert]")?.textContent).toContain("キーチェーン");
    expect(document.querySelector<HTMLButtonElement>(".model-keys > button")?.disabled).toBe(true);
  } finally {view.dispose();}
});

test("Solid search isolates app ranking, restores previous custom weights and discards outdated measurements",async()=>{
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["measureRanking"]>>>();
  const runs:string[]=[],cancelled:string[]=[];
  const standard={weights:defaultPreferences.searchWeights,ndcg:0.75,mrr:1};
  const sample={generatedAt:100,meetings:2,queries:5};
  let forgot=false;
  const view=settingsHarness({
    measureRanking:async({run,weights})=>{
      runs.push(run);
      if (runs.length===1) return late.promise;
      return {status:"ready",sample,comparison:{current:{...standard,weights},standard,
        recommended:{...standard,weights:{...weights,note:7}}}};
    },
    cancelRanking:async({run})=>{cancelled.push(run);},forgetRankingSample:async()=>{forgot=true;},
  });
  const {document,click,settle,window,saved}=view;
  try {
    await view.open("search");
    const note=document.querySelector<HTMLInputElement>(".ranking-fields input[name=note]")!;
    expect(note.disabled).toBe(true);
    await click(".ranking-options button:last-child");
    await click(".ranking-benchmark button");
    note.value="0";
    note.dispatchEvent(new window.Event("input",{bubbles:true}));
    await settle(12);
    expect(cancelled).toEqual(runs);
    expect(saved().searchWeights.note).toBe(0);
    expect(note.nextElementSibling?.textContent).toBe("0");
    await click(".ranking-benchmark button");
    late.resolve({status:"stale"});
    await settle();
    expect(document.querySelectorAll(".ranking-result tbody tr")).toHaveLength(3);
    await click(".use-ranking");
    expect(saved().searchWeights.note).toBe(7);
    expect(document.querySelector(".ranking-result")).toBeNull();
    await click(".ranking-undo button");
    expect(saved().searchWeights.note).toBe(0);
    await click(".forget-ranking");
    expect(forgot).toBe(true);
    expect(document.querySelector(".ranking-sample")).toBeNull();
    await click(".reset-ranking");
    expect(saved().searchWeights).toEqual(standard.weights);
  } finally {view.dispose();}
});

test("Solid search retries stale samples, stops measurement on navigation and ignores late results",async()=>{
  const sample={generatedAt:100,meetings:2,queries:5};
  const pending=Promise.withResolvers<Awaited<ReturnType<MainAPI["measureRanking"]>>>();
  const requests:boolean[]=[],cancelled:string[]=[];
  let last="";
  const view=settingsHarness({
    rankingSample:async()=>sample,
    measureRanking:async({reuse,run})=>{
      requests.push(reuse);last=run;
      return reuse ? {status:"stale"} : pending.promise;
    },
    cancelRanking:async({run})=>{cancelled.push(run);},
  });
  try {
    await view.open("search");
    await view.click(".ranking-benchmark button");
    expect(view.document.querySelector(".ranking-benchmark")?.textContent).toContain("対象の会議が変わりました");
    await view.click(".ranking-benchmark button");
    expect(requests).toEqual([true,false]);
    await view.click("[data-page=general]");
    expect(cancelled).toEqual([last]);
    await view.click("[data-page=search]");
    pending.resolve({status:"empty"});
    await view.settle();
    expect(view.document.querySelector(".ranking-benchmark")?.textContent).not.toContain("会議を保存すると");
  } finally {view.dispose();}
});

test("Solid dictionary guards replacement by revision, blocks an unconfirmed selection and keeps the installed dictionary offline",async()=>{
  const changes:Parameters<MainAPI["changeSearchDictionary"]>[0][]=[];
  const releases=[{id:"new",version:"6.1",installed:false,size:2000000},{id:"old",version:"5.0",installed:true,size:40}];
  const view=settingsHarness({
    searchDictionaries:async()=>({...dictionaryStatus(),entries:1,revision:changes.length ? "newer" : "before",
      invalid:!!changes.length,active:{user:"old",system:null}}),
    refreshSearchCatalog:async()=>({releases,cached:true}),
    changeSearchDictionary:async input=>{changes.push(input);},
  });
  const {document,click,select}=view;
  try {
    await view.open("search");
    expect(document.querySelector(".dictionary-system small")?.textContent).toContain("保存済み");
    expect(document.querySelector("#search-dictionary option[value=old]")?.hasAttribute("disabled")).toBe(true);
    await select("#search-dictionary","new");
    expect(document.querySelector(".dictionary-picker button")?.textContent).toContain("取得して選択");
    expect(document.querySelector<HTMLButtonElement>(".rebuild-index")?.disabled).toBe(true);
    await select("#search-dictionary","");
    await click(".dictionary-user .actions button:last-child");
    await click(".dictionary-confirm button");
    expect(changes).toHaveLength(0);
    await click(".dictionary-user .actions button:first-child");
    await click(".dictionary-confirm button:last-child");
    expect(changes).toMatchObject([{operation:"import",revision:"before"}]);
    expect(document.querySelector(".dictionary-current")?.textContent).toContain("ユーザー辞書");
    expect(document.querySelector(".dictionary-index")?.textContent).toContain("形式を確認");
    expect(document.querySelector<HTMLButtonElement>(".rebuild-index")?.disabled).toBe(true);
    await click(".dictionary-user .actions button:last-child");
    await click(".dictionary-confirm button:last-child");
    expect(changes[1]).toMatchObject({operation:"clear",revision:"newer"});
  } finally {view.dispose();}
});

test("Solid dictionary retries an unavailable status and cancels the displayed rebuild without polling after leaving",async()=>{
  const task={run:"one",operation:"rebuild",state:"running"} as const;
  let attempts=0,polls=0,cancelled="";
  const view=settingsHarness({
    searchDictionaries:async()=>{
      if (!attempts++) throw Error("offline");
      return {...dictionaryStatus(),progress:{...dictionaryStatus().progress,remaining:3,task}};
    },
    cancelSearchDictionary:async({run})=>{cancelled=run;},
    searchIndexProgress:async()=>{polls++;return dictionaryStatus().progress;},
  });
  try {
    await view.open("search");
    await view.click(".search-dictionaries [role=alert] button");
    expect(view.document.querySelector(".dictionary-index")?.textContent).toContain("残り 3 件");
    await view.click(".dictionary-index button");
    expect(cancelled).toBe(task.run);
    await view.click("[data-page=appearance]");
    await view.settle(300);
    expect(polls).toBe(0);
  } finally {view.dispose();}
});

test("Solid MCP publishes only saved access and ignores a previous client's late registration",async()=>{
  const gate=Promise.withResolvers<void>(),late=Promise.withResolvers<{registration:string}>();
  const copies:string[]=[];
  let preferences=defaultPreferences;
  const view=settingsHarness({
    settings:async()=>({preferences,version:"test"}),
    configure:async input=>{await gate.promise;preferences=input.preferences;},
    mcpConfig:async({client,write,copy})=>{
      if (client==="mcp.json") return late.promise;
      const registration=client+(write ? " --write" : "");
      if (copy) copies.push(registration);
      return {registration};
    },
  });
  const {click,select,settle,document}=view;
  const access=".local-mcp > div:first-of-type select";
  const config=()=>document.querySelector<HTMLTextAreaElement>(".mcp-registration textarea")?.value;
  try {
    await view.open("mcp");
    await select(".mcp-registration select","Codex");
    late.resolve({registration:"old"});
    await select(access,"write");
    expect(config()).toBe("Codex");
    expect(document.querySelector(".mcp-off")).not.toBeNull();
    expect(document.querySelector(".local-mcp [role=status]")?.textContent).toContain("オフ");
    gate.resolve();await settle(10);
    expect(config()).toBe("Codex --write");
    expect(document.querySelectorAll(".mcp-scope dt")).toHaveLength(7);
    await click(".mcp-registration button");
    expect(copies).toEqual(["Codex --write"]);
    await select(access,"organize");
    expect(document.querySelector(".mcp-scope")?.textContent).toContain("所属変更ができます");
    await select(access,"read");
    expect(config()).toBe("Codex");
    expect(document.querySelectorAll(".mcp-scope dt")).toHaveLength(5);
    await select(access,"off");
    expect(document.querySelector(".mcp-scope")).toBeNull();
    expect(preferences.mcp).toBe("off");
  } finally {view.dispose();}
});

test("Solid diagnostics copies filtered rows, ignores a paused refresh and confirms clearing the entire log",async()=>{
  const reads:(number|undefined)[]=[],copies:string[]=[];
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["diagnosticLog"]>>>();
  let cleared=0;
  const view=settingsHarness({
    diagnosticLog:async({revision})=>{
      reads.push(revision);
      return reads.length===1 ? {revision:2,temporary:true,entries:[{at:1,event:"launch"},{at:2,event:"issue:mic"}]} : late.promise;
    },
    copyDiagnosticLog:async({text})=>{copies.push(text);},
    clearDiagnosticLog:async()=>{cleared++;return {revision:3,entries:[],temporary:false};},
  });
  const {click,document,settle}=view;
  try {
    await view.open("diagnostics");
    expect(document.querySelector(".diagnostic-log [role=alert]")?.textContent).toContain("ディスク");
    await click(".diagnostic-filters button");
    await click(".diagnostic-toolbar [aria-description]");
    expect(copies[0]).toContain("マイク入力の問題");
    expect(copies[0]).not.toContain("Dahlia");
    await click('.diagnostic-filters [aria-label="一時停止"]');
    await click('.diagnostic-filters [aria-label="再読込"]');
    expect(reads).toEqual([undefined,2]);
    await click(".diagnostic-toolbar > button:last-of-type");
    await click(".diagnostic-toolbar dialog button");
    expect(cleared).toBe(0);
    await click(".diagnostic-toolbar > button:last-of-type");
    await click(".diagnostic-toolbar dialog button:last-child");
    late.resolve({revision:2,temporary:false,entries:[{at:3,event:"issue:mic"}]});
    await settle();
    expect(cleared).toBe(1);
    expect(document.querySelector(".diagnostic-list")?.textContent).toContain("ログはありません");
    expect(document.querySelector(".diagnostic-log [role=alert]")).toBeNull();
  } finally {view.dispose();}
});

test("Solid audio usage releases pending starts on navigation and clears private activity on pagehide",async()=>{
  const started=Promise.withResolvers<void>();
  const starts:string[]=[],stops:string[]=[],reads:string[]=[];
  const view=settingsHarness({
    startAudioUsage:async({id})=>{starts.push(id);await started.promise;},
    audioUsage:async({id})=>{reads.push(id);return {current:{input:["Zoom"],output:["other"]},changes:[]};},
    stopAudioUsage:async({id})=>{stops.push(id);},
  });
  const {click,document,window,settle}=view;
  try {
    await view.open("diagnostics");
    await click(".diagnostic-mode button:last-child");
    await click(".usage-toggle");
    await click("[data-page=general]");
    started.resolve();await settle();
    expect(stops).toEqual([starts[0]!]);
    expect(reads).toEqual([]);
    await click("[data-page=diagnostics]");
    await click(".diagnostic-mode button:last-child");
    await click(".usage-toggle");
    expect(document.querySelector(".usage-now")?.textContent).toContain("その他のアプリ");
    window.dispatchEvent(new window.Event("pagehide"));await settle();
    expect(document.querySelector(".usage-now")).toBeNull();
    expect(stops).toEqual(starts);
    expect(reads).toEqual([starts[1]!]);
  } finally {view.dispose();}
});

function settingsInput(view:ReturnType<typeof settingsHarness>,selector:string,value:string) {
  const field=view.document.querySelector<HTMLInputElement>(selector)!;
  field.value=value;
  field.dispatchEvent(new view.window.Event("input",{bubbles:true}));
  return view.settle(8);
}

test("Solid skills restore older content against the latest revision and respect pin and lock",async()=>{
  let locked=false;
  const writes:unknown[]=[];
  const entry={name:"prep",description:"prepare",revision:3,uses:2,created:1,archived:false,pinned:true};
  const view=settingsHarness({
    mySkills:async()=>[{...entry,locked}],
    skillVersion:async({revision})=>({...entry,revision,instructions:"instructions "+revision}),
    setSkillPolicy:async value=>{writes.push(value);locked=value.locked;},
    saveSkill:async value=>{writes.push(value);if (writes.length===1) throw Error("conflict");},
  });
  const {open,click,select,document}=view;
  try {
    await open("skills");
    await click(".skill-entry > button");
    await select(".skill-editor select","1");
    await click("[data-page=general]");
    await click("[data-page=skills]");
    expect(document.querySelector<HTMLTextAreaElement>(".skill-editor textarea")?.value).toBe("instructions 1");
    expect(document.querySelector<HTMLButtonElement>(".skill-editor button:nth-child(2)")?.disabled).toBe(true);
    await click(".skill-editor button");
    expect(document.querySelector(".skill-editor [role=alert]")).toBeTruthy();
    await click(".skill-editor button");
    expect(writes[1]).toMatchObject({revision:3,instructions:"instructions 1",archived:false});
    await click(".skill-entry label:last-child input");
    expect(writes[2]).toEqual({revision:3,name:"prep",locked:true,pinned:true});
    await click(".skill-entry > button");
    expect(document.querySelector<HTMLButtonElement>(".skill-editor button")?.disabled).toBe(true);
  } finally {view.dispose();}
});

test("Solid runtime retries the registry without losing input and uses the new revision on reset",async()=>{
  const writes:unknown[]=[];
  const url="https://registry.example.com/";
  const view=settingsHarness({changePiLaunch:async input=>{
    writes.push(input);
    if (writes.length===1) throw Error("offline");
    return {revision:"second",registry:url,variables:[]};
  }});
  const {document,open,click}=view;
  try {
    await open("runtime");
    await click(".pi-launch-controls button");
    await settingsInput(view,".pi-launch-dialog input",url);
    await click(".pi-save");
    expect(document.querySelector(".pi-launch-dialog [role=alert]")).toBeTruthy();
    await click(".pi-save");
    expect(writes[1]).toEqual({revision:"first",change:{action:"registry",registry:url}});
    await click(".pi-launch-controls button");
    await click(".pi-secondary");
    await click(".pi-save");
    expect(writes[2]).toEqual({revision:"second",change:{action:"registry",registry:""}});
  } finally {view.dispose();}
});

test("Solid plugin inspection releases cancelled previews and installs only the confirmed package",async()=>{
  const ids:string[]=[],cancelled:string[]=[],installed:string[]=[];
  const view=settingsHarness({
    inspectPlugin:async({id})=>{ids.push(id);return {name:"sample",version:"1",resources:[{name:"demo",description:"demo",body:"body",kind:"prompt"}]};},
    cancelPlugin:async({id})=>{cancelled.push(id);},
    installPlugin:async({id})=>{installed.push(id);return [{name:"sample",version:"1",id,enabled:true,skills:0,prompts:1,source:"npm:sample"}];},
  });
  const {open,click,document}=view;
  try {
    await open("plugins");
    await click(".plugin-heading button");
    await settingsInput(view,".plugin-preview input","npm:sample");
    await click(".plugin-preview .pi-save");
    expect(document.querySelector(".plugin-resources pre")?.textContent).toBe("body");
    await click(".plugin-preview .pi-secondary");
    expect(cancelled).toEqual([ids[0]]);
    await click(".plugin-preview .pi-save");
    expect(installed).toHaveLength(0);
    await click(".plugin-preview .pi-save");
    expect(installed).toEqual([ids[1]]);
    expect(cancelled).toHaveLength(1);
    expect(document.querySelector(".plugin-list [role=switch]")?.getAttribute("aria-checked")).toBe("true");
  } finally {view.dispose();}
});

test("Solid web tool clears secrets when changing provider and after a successful retry",async()=>{
  const writes:unknown[]=[];
  const state={revision:"one",installed:true,search:false,configured:[]};
  const view=settingsHarness({webSettings:async()=>state,changeWebAccess:async input=>{
    writes.push(input);
    if (writes.length===1) throw Error("offline");
    return {...state,revision:"two",configured:["braveApiKey"]};
  }});
  const {open,click,select,document}=view;
  const key=()=>document.querySelector<HTMLInputElement>(".web-keys input")!;
  try {
    await open("plugins");
    await click(".web-key-heading");
    await settingsInput(view,".web-keys input","discard");
    await select(".web-keys select","braveApiKey");
    expect(key().value).toBe("");
    await settingsInput(view,".web-keys input","example");
    await click(".web-key-controls button");
    expect(key().value).toBe("example");
    await click(".web-key-controls button");
    expect(key().value).toBe("");
    expect(writes[1]).toEqual({revision:"one",change:{action:"key",key:"braveApiKey",value:"example"}});
    expect(document.querySelector(".web-key-saved")?.textContent).toContain("Brave");
  } finally {view.dispose();}
});

test("Solid MCP import keeps masked headers through edits, warns on redirection and sends the selected digest",async()=>{
  const writes:unknown[]=[];
  const state={accounts:[],servers:[],models:[],linked:false,link:"",unavailable:{}};
  const view=settingsHarness({
    importCandidates:async({source})=>source==="Claude" ? [] : [{source,identity:"same",name:"demo",type:"http",endpoint:"example",digest:"original",disabled:true,ignored:["tools"]}],
    importDraft:async()=>({name:"demo",type:"http",url:"https://example.org",headers:[["Test","fixture"]],envHeaders:[],bearer:""}),
    connections:async input=>{
      if (input.action==="read") return state;
      writes.push(input);
      if (writes.length===1) throw Error("conflict");
      return {...state,servers:[{name:"demo",id:"server",type:"http",source:"Dahlia",copiedFrom:"Codex",intakeService:"",restrictDiscovery:false,enabled:[],endpoint:"example"}]};
    },
  });
  const {open,click,document}=view;
  try {
    await open("connections");
    await click(".mcp-candidate button");
    const selector='.mcp-rows input[type=password]';
    const field=document.querySelector<HTMLInputElement>(selector)!;
    expect(field.value).toBe("fixture");
    await settingsInput(view,selector,"updated");
    expect(document.querySelector(selector)).toBe(field);
    await settingsInput(view,'.mcp-confirm [aria-label="URL"]',"https://other.example.org");
    expect(document.querySelector(".mcp-warning")).toBeTruthy();
    await click(".mcp-confirm .primary");
    expect(document.querySelector(".mcp-confirm [role=alert]")).toBeTruthy();
    await click(".mcp-confirm .primary");
    expect(writes[1]).toMatchObject({action:"import",source:"Codex",digest:"original",draft:{headers:[["Test","updated"]],url:"https://other.example.org"}});
    expect(document.querySelector(".mcp-candidate button")).toBeNull();
    expect(document.querySelector<HTMLInputElement>(".mcp-managed input")?.checked).toBe(false);
  } finally {view.dispose();}
});

test("Solid connection keeps alternate drafts only until cancel and rejects a failed enable",async()=>{
  const actions:string[]=[];
  const view=settingsHarness({connections:async input=>{
    actions.push(input.action);
    if (input.action!=="read") throw Error("offline");
    return {accounts:["example"],servers:[{source:"Unity",host:"example",name:"test",id:"one",enabled:[]}],models:[],linked:false,link:"",unavailable:{}};
  }});
  const {open,click,document}=view;
  try {
    await open("connections");
    await click(".mcp-add");
    const command=".mcp-confirm label:nth-of-type(2) input";
    await settingsInput(view,command,"demo");
    await click(".mcp-type button:last-child");
    await settingsInput(view,'.mcp-confirm [aria-label="URL"]',"https://example.org/?key=sample");
    expect(document.querySelector<HTMLInputElement>('.mcp-confirm [aria-label="URL"]')?.type).toBe("password");
    await click(".mcp-type button");
    expect(document.querySelector<HTMLInputElement>(command)?.value).toBe("demo");
    await click(".mcp-confirm button");
    await click(".mcp-add");
    expect(document.querySelector<HTMLInputElement>(command)?.value).toBe("");
    await click(".mcp-confirm button");
    await click(".mcp-managed input");
    expect(actions).toEqual(["read","enable"]);
    expect(document.querySelector<HTMLInputElement>(".mcp-managed input")?.checked).toBe(false);
    expect(document.querySelector(".connection-settings [role=alert]")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid connector refresh keeps the expanded workspace and writes only its selected services",async()=>{
  const host="example",name="demo.echo.tool";
  const writes:unknown[]=[];
  let services:string[]=[];
  const view=settingsHarness({
    gateways:async()=>[{host,services},{host:"other",services:["different"]}],
    gatewayRefresh:async()=>[{name,signInState:"signedIn"}],
    gatewayServices:async input=>{writes.push(input);services=input.services;},
  });
  const {open,click,document}=view;
  try {
    await open("connectors");
    const row='.gateway-accounts details[data-host="example"]';
    const details=document.querySelector<HTMLDetailsElement>(row)!;
    details.open=true;
    await click(row+" button");
    expect(document.querySelector(row)).toBe(details);
    await click(row+" input[type=checkbox]");
    expect(writes).toEqual([{host,services:[name]}]);
    expect(details.open).toBe(true);
    expect(details.textContent).toContain("接続済み");
    await click(row+" input[type=checkbox]");
    expect(writes[1]).toEqual({host,services:[]});
  } finally {view.dispose();}
});

test("Solid settings navigate from a filtered child to the whole processing flow without losing focus",async()=>{
  const view=settingsHarness();
  const {document,window,click,open,settle}=view;
  try {
    await open("general");
    await settingsInput(view,".settings-search input","Screenshot capture");
    const current=()=>document.querySelector<HTMLButtonElement>(".settings-pages nav [aria-current]");
    expect(current()?.getAttribute("data-page")).toBe("recording");
    expect(document.querySelector(".processing-grid [aria-pressed=true]")?.getAttribute("data-page")).toBe("screenshots");
    for (const target of ["vision","workspace","generation","recording","subtitles","screenshots"]) {
      await click(".processing-grid [data-page="+target+"]");
      expect(document.querySelector("[data-category="+target+"]")).toBeTruthy();
      expect(document.activeElement?.getAttribute("data-page")).toBe(target);
      expect(document.activeElement?.getAttribute("aria-pressed")).toBe("true");
    }
    const query=document.querySelector<HTMLInputElement>(".settings-search input")!;
    expect(query.value).toBe("");
    function press(key:string) {
      document.activeElement?.dispatchEvent(new window.KeyboardEvent("keydown",{key,bubbles:true,cancelable:true}));
    }
    query.focus();press("ArrowDown");await settle();
    expect(document.activeElement).toBe(current()!);
    press("End");
    expect(document.activeElement?.classList.contains("guide-link")).toBe(true);
    press("Home");press("ArrowUp");
    expect(document.activeElement).toBe(query);
  } finally {view.dispose();}
});

test("Solid connector cancels only the pending login and reloads its workspace before unlocking navigation",async()=>{
  const result=Promise.withResolvers<void>();
  let cancelled=0,reads=0;
  const view=settingsHarness({
    gateways:async()=>{reads++;return [{host:"example",services:[]}];},
    gatewayLogin:()=>result.promise,
    cancelSignIn:async()=>{cancelled++;result.reject(Error("cancelled"));},
  });
  const {open,document,click}=view;
  try {
    await open("connectors");
    const before=reads;
    await click(".gateway-accounts details .actions button:nth-child(2)");
    const general=()=>document.querySelector<HTMLButtonElement>("[data-page=general]")!;
    expect(general().disabled).toBe(true);
    await click(".gateway-accounts [role=status] button");
    expect(cancelled).toBe(1);
    expect(reads).toBe(before+1);
    expect(general().disabled).toBe(false);
    expect(document.querySelector(".gateway-accounts [role=alert]")).toBeTruthy();
  } finally {view.dispose();}
});

test("Solid skills apply only the latest workspace change and keep an open editor against its original revision",async()=>{
  const entry={name:"prep",description:"prepare",revision:1,uses:0,created:1,archived:false,pinned:false,locked:false};
  const stale=Promise.withResolvers<(typeof entry)[]>();
  let reads=0;
  const view=settingsHarness({
    mySkills:async()=>++reads===2 ? stale.promise : [{...entry,revision:reads,locked:reads===3}],
    skillVersion:async()=>({...entry,instructions:"original"}),
  });
  const {open,click,document,changes,settle}=view;
  const change=(kind:string)=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind}}));
  try {
    await open("skills");
    await click(".skill-entry > button");
    await settingsInput(view,".skill-editor textarea","draft");
    change("plugins");await settle();
    expect(reads).toBe(1);
    change("skills");change("skills");await settle();
    stale.resolve([entry]);await settle();
    const field=document.querySelector<HTMLTextAreaElement>(".skill-editor textarea")!;
    expect(field.value).toBe("draft");
    expect(field.readOnly).toBe(true);
    await click(".skill-editor button:last-child");
    expect(document.querySelector(".skill-entry button")?.textContent).toContain("第3版");
  } finally {view.dispose();}
});

test("an empty library distinguishes first use from searches with no matches in each scope",async()=>{
  const view=settingsHarness({readLibraryPage:async()=>({
    version:1,snapshot:{items:[],more:false,images:{items:[],more:false},projects:{items:[],more:false}},
  })});
  const {document,settle,window,click,setLanguage}=view;
  const message=()=>document.querySelector("aside .notice[role=status]")?.textContent;
  try {
    await settle(10);
    expect(message()).toBe("録音やメモを始めると、ここに会議が並びます。");
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="missing";
    input.dispatchEvent(new window.Event("input",{bubbles:true}));await settle(220);
    expect(message()).toBe("条件に合う会議がありません");
    await click('aside [data-scope=images]');
    expect(message()).toBe("一致する画像はありません。");
    setLanguage("en");await settle();
    expect(message()).toBe("No matching images.");
    await click('aside [data-scope=projects]');
    expect(message()).toBe("No matching projects.");
  } finally {view.dispose();}
});

test("the empty dashboard opens permissions without prompting and hides setup links once meetings exist",async()=>{
  let prompts=0,empty=true;
  const view=settingsHarness({
    recents:async()=>({meetings:empty ? [] : [entry("a")],projects:[]}),
    permissions:async()=>({microphone:"notDetermined",systemAudio:"requiresReview",screen:"restricted",calendar:"granted"}),
    requestPermission:async()=>{prompts++;throw Error("unexpected permission request");},
  });
  const {click,document,settle,setLanguage,changes}=view;
  try {
    await settle();await click('.window-navigation [aria-label="ダッシュボード"]');
    expect(document.querySelector(".dashboard-setup")?.textContent).toContain("アクセス権を確認");
    setLanguage("en");await settle();
    expect(document.querySelector(".dashboard-setup")?.textContent).toContain("Check permissions");
    await click(".dashboard-setup button:last-child");
    expect(document.querySelector(".settings-dialog[open] [data-category=permissions] [data-permission=microphone]")).toBeTruthy();
    expect(prompts).toBe(0);
    await click(".settings-dialog > .session button");
    empty=false;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"meetings",ids:["a"]}}));await settle();
    expect(document.querySelector(".home .recent-meeting")).toBeTruthy();
    expect(document.querySelector(".dashboard-setup")).toBeNull();
  } finally {view.dispose();}
});

test("Solid setup guide resumes only this workspace, saves before advancing and reopens from settings after completion",async()=>{
  const pending=Promise.withResolvers<void>();
  let prefs:typeof defaultPreferences={...defaultPreferences,source:"both"};
  const view=settingsHarness({
    settings:async()=>({preferences:prefs,version:"test"}),
    configure:async input=>{await pending.promise;prefs={...prefs,...input.preferences};},
  });
  const {click,document,window,select,settle}=view;
  const marker=()=>window.localStorage.getItem("setup-guide:workspace");
  try {
    window.localStorage.setItem("setup-guide:other","calendar");
    await settle();
    await click('.window-navigation [aria-label="ダッシュボード"]');
    await click(".dashboard-setup .setup-entry");
    expect(marker()).toBe("recording");
    await select(".setup-guide [name=source]","mic");
    await click(".setup-steps button:nth-child(2)");
    expect(marker()).toBe("recording");
    pending.resolve();await settle(10);
    expect(marker()).toBe("permissions");
    expect(document.activeElement?.id).toBe("setup-title");
    expect(document.querySelector('[data-required=true] [data-permission=systemAudio]')).toBeNull();
    await click(".setup-top button");
    expect(document.querySelector(".setup-entry")?.textContent).toContain("再開");
    await click(".setup-entry");
    expect(document.querySelector(".setup-body [data-category=permissions]")).toBeTruthy();
    await click(".setup-steps button:last-child");
    expect(document.querySelector(".setup-review")?.textContent).toContain("マイクのみ");
    await click(".setup-next");
    expect(marker()).toBe("done");
    expect(document.querySelector(".setup-entry")).toBeNull();
    expect(document.querySelector(".dashboard-setup")?.textContent).toContain("録音と文字起こしの設定");
    await click(".dashboard-setup button:first-child");
    expect(document.querySelector(".settings-dialog[open] [data-category=recording] [name=source]")).toBeTruthy();
    expect(marker()).toBe("done");
    await click(".settings-dialog > .session button");
    await click('.window-navigation [aria-label="設定"]');
    await settingsInput(view,".settings-search input","guide setup");
    await click(".guide-result button");
    expect(marker()).toBe("recording");
    expect(window.localStorage.getItem("setup-guide:other")).toBe("calendar");
  } finally {pending.resolve();view.dispose();}
});

async function automationHarness(overrides:Partial<MainAPI>) {
  const view=botHarness({agentProfile:async({id})=>({...storedBot,id}),...overrides});
  await view.settle();
  await view.click("#sidebar-chat");
  await view.click(".sidebar-automations");
  const choose=async(value:string)=>{
    const menu=view.document.querySelector<HTMLButtonElement>('.automation-menu [value="'+value+'"]')!;
    Object.assign(menu.parentElement!,{hidePopover(){}});
    menu.click();await view.settle();
  };
  return {...view,choose};
}
const automationSave=".automation-list .editor-dialog-actions .primary";
const automationOwner=".automation-list > .editor-fields > label select";

test("automation and intake editors translate in place without resetting the prompt",async()=>{
  const view=await automationHarness({});
  const {document,settle,setLanguage}=view;
  try {
    await view.click(".automation-list .primary");
    await view.type(".automation-editor textarea","Keep this");
    const dialog=document.querySelector(".automation-list .editor-dialog[open]")!;
    setLanguage("en");await settle();
    expect(dialog.getAttribute("aria-label")).toBe("Create automation");
    expect(dialog.querySelector(".automation-trigger bdi")?.textContent).toBe("Schedule");
    expect(dialog.querySelector("textarea")?.value).toBe("Keep this");
    await view.choose("gmail");
    const intake=document.querySelector(".automation-list .editor-dialog[open]")!;
    expect(intake.getAttribute("aria-label")).toBe("Create automation");
    setLanguage("ja");await settle();
    expect(intake.getAttribute("aria-label")).toBe("オートメーションを作成");
    await view.choose("schedule");
    expect(document.querySelector<HTMLTextAreaElement>(".automation-editor textarea")?.value).toBe("Keep this");
  } finally {view.dispose();}
});

test("Solid automations save a personal weekly schedule without Bot access and keep the revision on pause",async()=>{
  const saves:unknown[]=[],actions:unknown[]=[];
  let models=0;
  const view=await automationHarness({
    agentModels:async()=>{models++;return {unattended:null,intake:null};},
    savePersonalSchedule:async input=>{saves.push(input);},
    personalSchedules:async()=>saves.length ? [{id:"daily",revision:8,trigger:"monday",minutes:540,prompt:"Plan",enabled:true,status:"ready",thread:null,due:10}] : [],
    changePersonalSchedule:async input=>{actions.push(input);},
  });
  try {
    await view.click(".automation-list .primary");await view.choose("weekly");
    await view.type(".automation-editor textarea","Plan");await view.click(automationSave);
    expect(saves).toHaveLength(1);
    expect(saves[0]).toMatchObject({trigger:"monday",minutes:540,prompt:"Plan"});
    expect(models).toBe(0);
    view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent:""}}));await view.settle();
    await view.click(".automation-list .agent-task .actions button:nth-child(2)");
    expect(actions).toEqual([{id:"daily",revision:8,action:"pause"}]);
  } finally {view.dispose();}
});

test("Solid automations require a Bot for calendar events, retain conditions and save the reviewed model",async()=>{
  const saves:unknown[]=[];
  const view=await automationHarness({agentRoster:async()=>[storedBot],schedule:async input=>{saves.push(input);return "id";}});
  const {document,click,choose,type,select}=view;
  try {
    await click(".automation-list .primary");await choose("calendar");
    await type(".automation-editor textarea","Prepare");await choose("before");
    const disabled=()=>document.querySelector<HTMLButtonElement>(automationSave)!.disabled;
    expect(disabled()).toBe(true);
    await select(".automation-bot select","one");await click(".trigger-conditions button.quiet");
    expect(disabled()).toBe(true);
    const field=".trigger-condition input";
    const input=document.querySelector(field);
    await type(field,"Test");expect(document.querySelector(field)).toBe(input);
    await type("#calendar-lead","0");expect(disabled()).toBe(true);
    await type("#calendar-lead","15");await click(automationSave);
    expect(saves).toHaveLength(1);
    expect(saves[0]).toMatchObject({agent:"one",trigger:"calendar",expectedAutomatic:null,
      calendar:{eventAt:"before",leadHours:0.25,conditions:[{field:"title",value:"Test",operator:"contains"}]}});
    expect(document.querySelector(".automation-status")?.textContent).toContain("停止中");
  } finally {view.dispose();}
});

test("Solid automations isolate external event drafts and reset tool retention after a Bot change",async()=>{
  const connections:string[]=[],saves:unknown[]=[];
  const view=await automationHarness({
    agentRoster:async()=>[storedBot,{...storedBot,id:"two",name:"Second"}],
    agentModels:async()=>({unattended:null,intake:{provider:"test",model:"chat",thinking:"low"}}),
    intakeConnections:async({agent})=>{
      connections.push(agent);
      return {partial:false,connections:[{host:"test.cloud.databricks.com",registration:agent,server:"gmail",service:"system.ai.gmail"}]};
    },
    saveIntake:async input=>{saves.push(input);return "id";},
  });
  const {click,choose,document,select,type}=view;
  try {
    await click(".automation-list .primary");await choose("gmail");
    expect(document.querySelector(".external-automation")?.textContent).toContain("Bot が必要");
    expect(connections).toBeEmpty();
    await select(".automation-bot select","one");
    await click(".intake-criteria [role=tab]:last-child");
    await type(".intake-prompt textarea","Only dates");
    await click(".intake-retention input");
    await select(".automation-bot select","two");
    expect(document.querySelector<HTMLInputElement>(".intake-retention input")?.checked).toBe(false);
    expect(document.querySelector<HTMLTextAreaElement>(".intake-prompt textarea")?.value).toBe("Only dates");
    expect(connections).toEqual(["one","two"]);
    await click(automationSave);
    expect(saves).toHaveLength(1);
    expect(saves[0]).toMatchObject({agent:"two",connection:{registration:"two"},rule:{prompt:"Only dates"},enabled:true,keepToolDetails:false});
  } finally {view.dispose();}
});

test("Solid automations block external access when intake is denied and ignore unrelated notifications",async()=>{
  let reads=0,connections=0;
  const view=await automationHarness({
    agentRoster:async()=>[storedBot],
    agentProfile:async()=>({...storedBot,workerDenied:["event_record"]}),
    intakeSources:async()=>{reads++;return [];},
    intakeConnections:async()=>{connections++;return {connections:[],partial:false};},
  });
  try {
    await view.select(automationOwner,"one");
    expect(reads).toBe(1);
    await view.click(".agent-task-toolbar .primary");await view.choose("slack");
    expect(view.document.querySelector(".external-automation")?.textContent).toContain("取り込みが禁止");
    expect(view.document.querySelector<HTMLButtonElement>(automationSave)?.disabled).toBe(true);
    const notify=(agent:string)=>view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent}}));
    notify("two");await view.settle();expect(reads).toBe(1);
    notify("one");notify("one");await view.settle();expect(reads).toBe(2);
    expect(connections).toBe(0);
    expect(view.document.querySelectorAll(".external-automation")).toHaveLength(1);
  } finally {view.dispose();}
});

test("Solid automations keep history available for retired sources and only read tool details on demand",async()=>{
  const service="system.ai.gmail",calls:unknown[]=[];
  const run={id:"result",started:1,since:0,finished:2,status:"success" as const,observed:1,added:1};
  const choice={provider:route.provider,model:route.model};
  const view=await automationHarness({
    models:async()=>[route],
    agentModels:async()=>({unattended:choice,intake:choice}),
    agentRoster:async()=>[storedBot],
    intakeSources:async()=>[{agent:"one",id:"old",revision:1,connection:{service,registration:"first",host:"example.com"},
      enabled:false,rule:initialRule(service),keepToolDetails:false,due:1,since:null,last:run,binding:{key:"old",state:"retired"}}],
    intakeHistory:async()=>[{...run,toolCount:1,detailsCount:1,destination:choice,prompt:"Check",response:"Found"}],
    intakeToolCalls:async()=>[{ordinal:1,name:"list",failed:false,hasDetails:true}],
    intakeToolDetails:async input=>{calls.push(input);return {input:"example",inputTruncated:false,result:null,resultTruncated:false};},
    clearIntakeToolDetails:async input=>{calls.push(input);},
  });
  const {document,settle,window,click}=view;
  try {
    await view.select(automationOwner,"one");
    const label="Dahlia / "+route.workspace+" / "+route.service;
    expect(document.querySelector(".automation-status")?.textContent).toContain(label);
    expect(document.querySelector(".intake-default")?.textContent).toContain(label);
    expect(document.querySelector(".intake-retired")?.textContent).not.toContain("再開");
    await click(".intake-source .agent-task-meta button");
    const details=document.querySelector<HTMLDetailsElement>(".intake-run")!;
    details.open=true;details.dispatchEvent(new window.Event("toggle"));await settle();
    expect(details.textContent).toContain(label);
    expect(calls).toBeEmpty();
    await click(".intake-tools li button");
    expect(document.querySelector(".intake-tool-details")?.textContent).toContain("example");
    expect(calls).toEqual([{agent:"one",id:"old",run:"result",ordinal:1}]);
    await click(".intake-tools-header > button");
    await click(".intake-tools dialog[open] button:last-child");
    expect(calls.at(-1)).toEqual({agent:"one",id:"old",run:"result"});
    expect(document.querySelector(".intake-tool-details")).toBeNull();
  } finally {view.dispose();}
});

test("Solid automations reject stale edits and leave the unsaved personal prompt in place",async()=>{
  const pending=Promise.withResolvers<void>(),writes:unknown[]=[];
  const view=await automationHarness({
    personalSchedules:async()=>[{id:"daily",revision:3,trigger:"daily",minutes:540,prompt:"Plan",enabled:true,status:"ready",thread:null,due:10}],
    savePersonalSchedule:async input=>{writes.push(input);await pending.promise;},
  });
  const {document,settle,click,type}=view;
  try {
    await click(".automation-list .agent-task button");
    await type(".automation-editor textarea","Edited");
    await click(automationSave);await click(automationSave);
    expect(writes).toHaveLength(1);
    expect(writes[0]).toMatchObject({previous:{id:"daily",revision:3},prompt:"Edited"});
    pending.reject(Error("別の変更"));await settle();
    expect(document.querySelector(".automation-list [role=alert]")?.textContent).toContain("別の変更");
    expect(document.querySelector<HTMLTextAreaElement>(".automation-editor textarea")?.value).toBe("Edited");
    await click(".automation-list .editor-dialog-actions button");
    await click(".automation-list .editor-dialog-actions button:last-child");
    expect(document.querySelector(".automation-editor")).toBeNull();
  } finally {view.dispose();}
});

test("Solid automations open connector settings from their own editor and retain the draft when returning",async()=>{
  const view=await automationHarness({agentRoster:async()=>[storedBot]});
  const {document,click,type,select,choose,settle,changes}=view;
  try {
    await click(".automation-list .primary");await choose("gmail");await select(".automation-bot select","one");
    await type(".automation-name","Mail draft");
    let opened=false;
    changes.dispatchEvent(new CustomEvent("revealSetting",{cancelable:true,detail:{destination:{page:"calendar"},
      resolve:(value:boolean)=>{opened=value;}}}));
    await settle();
    expect(opened).toBe(false);
    await click(".intake-setup button:last-child");
    expect(document.querySelector(".settings-dialog[open] [data-page=connectors][aria-current]")).not.toBeNull();
    await click(".settings-dialog > .session button");
    expect(document.querySelector(".settings-dialog")).toBeNull();
    expect(document.querySelector<HTMLInputElement>(".automation-name")?.value).toBe("Mail draft");
  } finally {view.dispose();}
});

test("Solid automations require an explicit connection for partial results and never retain tools on paused save",async()=>{
  const writes:unknown[]=[];
  const view=await automationHarness({
    agentRoster:async()=>[storedBot],
    agentModels:async()=>({unattended:null,intake:{provider:"test",model:"chat",thinking:"low"}}),
    intakeConnections:async()=>({partial:true,connections:[{host:"test.cloud.databricks.com",registration:"one",service:"system.ai.gmail",server:"gmail"}]}),
    saveIntake:async input=>{writes.push(input);return "saved";},
  });
  const {document,click,select,choose}=view;
  try {
    await select(automationOwner,"one");await click(".agent-task-toolbar .primary");await choose("gmail");
    expect(document.querySelector<HTMLButtonElement>(automationSave)?.disabled).toBe(true);
    await select('.automation-bot select[aria-label="読み取るサービス"]',"0");
    await click(".intake-retention input");
    await click(".automation-list .editor-dialog-actions button:nth-child(2)");
    expect(writes).toHaveLength(1);
    expect(writes[0]).toMatchObject({agent:"one",connection:{registration:"one"},enabled:false,keepToolDetails:false});
  } finally {view.dispose();}
});

test("Solid automations keep a checklist draft when a background task changes its version",async()=>{
  let version="a";
  const view=await automationHarness({
    agentRoster:async()=>[storedBot],
    reviewDocument:async()=>({body:"- [ ] Follow up",version,waiting:0,undelivered:false}),
  });
  const {document,click,select,changes,settle}=view;
  try {
    await select(automationOwner,"one");await click(".review-list");await click(".review-item input");
    expect(document.querySelector<HTMLInputElement>(".review-item input")?.checked).toBe(true);
    version="b";
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent:"one",result:true}}));await settle();
    expect(document.querySelector(".automation-list [role=alert]")?.textContent).toContain("別の変更");
    expect(document.querySelector<HTMLButtonElement>(automationSave)?.disabled).toBe(true);
    await click(".agent-instruction-heading button");
    expect(document.querySelector<HTMLTextAreaElement>(".automation-list textarea")?.value).toBe("- [x] Follow up");
  } finally {view.dispose();}
});

function panelHarness(overrides:Partial<MainAPI>) {
  return botHarness({
    agentRoster:async()=>[storedBot],agentProfile:async()=>storedBot,
    refreshChat:async()=>({threads:[],atCapacity:false,agentThread:"b"}),
    mainChat:async location=>({workspace:"workspace",configured:true,detached:false,location,agent:storedBot}),
    conversations:async input=>({...conversation(input.thread!),agentThread:"b"}),
    ...overrides,
  });
}

test("a Bot's first draft appears alongside personal history and never becomes a personal draft",async()=>{
  const view=panelHarness({
    refreshChat:async()=>({threads:[],atCapacity:false}),
    conversations:async input=>input.scope==="personal" ? conversation(input.thread!) : {...conversation(""),threads:[],messages:[]},
  });
  const {document,click,type,settle,setLanguage}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");
    await type(".main-chat textarea","For Tracker");
    const draft=()=>document.querySelector("aside [data-draft]");
    expect(draft()?.textContent).toContain("For Tracker");
    expect(draft()?.textContent).toContain("未送信");
    expect(document.querySelector("aside .thread-section")?.textContent).toContain("thread a");
    setLanguage("en");await settle();
    expect(draft()?.textContent).toContain("Unsent draft");
    await click("aside .thread-create");
    expect(draft()).toBeNull();
    expect(document.querySelector<HTMLTextAreaElement>(".main-chat textarea")?.value).toBe("");
    await click(".agent-sidebar-row button");
    expect(document.querySelector<HTMLTextAreaElement>(".main-chat textarea")?.value).toBe("For Tracker");
    await type(".main-chat textarea","");
    expect(draft()).toBeNull();
  } finally {view.dispose();}
});

test("Solid Bot panel scopes event reads, expands tasks on demand and leaves chat mounted",async()=>{
  const reads:unknown[]=[],tasks:unknown[]=[];
  const view=panelHarness({
    agentEvents:async query=>{
      reads.push(query);
      return {events:[{id:"job",kind:"timer",received:100,title:query.before ? "Older":"Today",status:"completed",notice:"report",runMode:"manual"}],
        next:query.before ? undefined : "cursor"};
    },
    inbox:async query=>{tasks.push(query);return inboxPage();},
  });
  const {document,window,click,changes,settle}=view;
  const change=(agent:string)=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent}}));
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");
    const chat=document.querySelector(".main-chat");
    expect(chat).not.toBeNull();
    expect(reads).toHaveLength(0);
    await click(".dock-toggle");
    expect(document.querySelector(".event-line")?.textContent).toContain("Today");
    change("two");await settle();
    expect(reads).toHaveLength(1);
    expect(tasks).toHaveLength(0);
    await click(".event-line");
    expect(tasks).toEqual([{agent:"one",task:"job"}]);
    expect(document.querySelector(".event-detail")?.textContent).toContain("Summary");
    await click(".event-timeline > .actions button");
    expect(document.querySelector(".event-line")?.textContent).toContain("Older");
    expect(document.querySelector(".event-detail")).toBeNull();
    change("one");change("one");await settle();
    expect(reads).toHaveLength(3);
    document.querySelector("#agent-panel-events")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"ArrowRight",bubbles:true}));
    await settle();
    expect(document.activeElement?.id).toBe("agent-panel-settings");
    await click("[data-detail=schedules]");
    expect(document.querySelector(".agent-settings-path")?.textContent).toContain("オートメーション");
    await click(".agent-settings-path button");
    expect(document.activeElement?.getAttribute("data-detail")).toBe("schedules");
    await click(".dock-toggle");
    change("one");await settle();
    expect(reads).toHaveLength(3);
    expect(document.querySelector(".main-chat")).toBe(chat);
  } finally {view.dispose();}
});

test("a Bot's first send resolves its thread without dismissing settings edited during the request",async()=>{
  const sent=Promise.withResolvers<string>();
  let calls=0;
  const view=panelHarness({
    refreshChat:async()=>({threads:[],atCapacity:false}),
    conversations:async input=>input.thread ? {...conversation(input.thread),agentThread:input.thread} :
      {...conversation(""),threads:[],messages:[]},
    sendChat:async()=>{calls++;return sent.promise;},
  });
  const {document,click,type,settle,window}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");
    await type(".main-chat textarea","最初のメッセージ");
    document.querySelector("textarea")!.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
    await settle();
    expect(calls).toBe(1);
    await click(".agent-settings");
    const name='.agent-dock[data-overlay] [aria-label="Bot 名"]';
    const field=document.querySelector<HTMLInputElement>(name)!;
    field.focus();await type(name,"入力途中");
    sent.resolve("b");await settle(12);
    expect(document.querySelector(".main-chat")?.textContent).toContain("answer b");
    expect(field.isConnected).toBeTrue();
    expect(field.value).toBe("入力途中");
    expect(document.activeElement===field).toBeTrue();
    expect(calls).toBe(1);
  } finally {view.dispose();}
});

test("a new personal chat cannot discard Bot settings when the Bot chat is detached or unavailable",async()=>{
  for (const detached of [true,false]) {
    const view=panelHarness({
      mainChat:async location=>{
        if (location.scope==="agent" && !detached) throw Error("unavailable");
        return {workspace:"workspace",configured:true,detached:location.scope==="agent",location};
      },
      saveAgent:async()=>{throw Error("offline");},
    });
    const {click,type,document,window,changes,settle}=view;
    const name='.agent-dock [aria-label="Bot 名"]';
    try {
      await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");await click(".agent-settings");
      const field=document.querySelector<HTMLInputElement>(name)!;
      field.focus();await type(name,"未保存の変更");field.blur();await settle();
      expect(document.querySelector(".panel-save")?.textContent).toContain("offline");
      const start=document.querySelector<HTMLButtonElement>('.window-navigation [aria-label="個人チャット"]')!;
      for (const attempt of [()=>start.click(),()=>changes.dispatchEvent(new Event("newChat")),
        ()=>window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"n",metaKey:true,shiftKey:true}))]) {
        attempt();await settle();
        expect(field.isConnected).toBeTrue();
        expect(field.value).toBe("未保存の変更");
        expect(document.activeElement?.matches(".panel-save")).toBeTrue();
      }
      await click(".panel-save button");
      start.click();await settle();
      expect(document.querySelector(".agent-dock")).toBeNull();
      expect(document.querySelector(".main-chat textarea")).toBeTruthy();
    } finally {view.dispose();}
  }
});

test("Solid Bot panel holds a failed inline edit over refresh, retries the original revision and can discard",async()=>{
  const saves:unknown[]=[];
  let bot=storedBot;
  const view=panelHarness({
    agentProfile:async()=>bot,
    saveAgent:async input=>{
      saves.push([input.name,input.revision]);
      if (saves.length===1) throw Error("offline");
      bot={...bot,name:input.name,revision:8};
      return bot.id;
    },
  });
  const {click,type,document,settle,changes}=view;
  const name='.agent-dock [aria-label="Bot 名"]';
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");await click(".agent-settings");
    const field=document.querySelector<HTMLInputElement>(name)!;
    field.focus();await type(name,"Revised");
    expect(saves).toHaveLength(0);
    field.blur();await settle();
    expect(saves).toEqual([["Revised",7]]);
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"agents",id:"one"}}));await settle();
    await click(".dock-toggle");await click("#agent-panel-events");
    expect(document.querySelector(".panel-save")?.textContent).toContain("offline");
    expect(field.value).toBe("Revised");
    await click(".panel-save .primary");
    expect(saves).toEqual([["Revised",7],["Revised",7]]);
    expect(document.querySelector(".panel-save")).toBeNull();
    field.focus();await type(name,"");field.blur();await settle();
    await click(".panel-save button");
    expect(field.value).toBe("Revised");
    await click("[data-detail=Soul]");
    expect(document.querySelector(".agent-instructions")?.textContent).toContain("Original");
    await click(".agent-settings-path button");
    await click("[data-detail=skills]");
    expect(document.querySelector(".folder-skills")?.textContent).toContain("スキルはありません");
  } finally {view.dispose();}
});

test("Solid Bot panel files use catalog revisions, follow local links and unregister without deleting the document",async()=>{
  const writes:unknown[]=[],opened:unknown[]=[];
  const file={name:{ja:"Guide",en:"Guide"},path:"views/start.md"};
  const view=panelHarness({
    agentHome:async()=>({revision:"first",views:[],conflicts:[]}),
    agentViewCatalog:async()=>({revision:"next",views:[file]}),
    agentFile:async({path})=>({body:path===file.path ? "[Next](next.md)" : "Details",version:"v1"}),
    registerView:async input=>{writes.push(input);},showAgentView:async input=>{opened.push(input);},
  });
  const {document,click,settle,type}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");await click('.agent-section[aria-label="ファイル"]');
    await click(".view-library-tools h2 + button");
    await type("input[name=ja]","Guide");await type("input[name=path]",file.path);
    await click(".editor-dialog .primary");
    expect(writes).toEqual([{id:"one",revision:"first",previous:undefined,view:file}]);
    const tools=".agent-document .view-document-tools";
    expect(!!document.querySelector(".agent-document .electrobun-webkit-app-region-drag")).toBe(false);
    expect(document.querySelector(tools)?.textContent).not.toContain("戻る");
    expect(document.querySelector(tools+' [aria-label="ビューを編集"]')).toBeTruthy();
    await click(".agent-document a");
    expect(document.querySelector(".agent-document")?.textContent).toContain("Details");
    expect(document.querySelector(tools)?.textContent).toContain("戻る");
    expect(document.querySelector(tools+' [aria-label="ビューを編集"]')).toBeNull();
    await click(".agent-document .view-action");
    expect(opened).toEqual([{id:"one",path:"views/next.md"}]);
    await click(tools+" button");
    expect(document.querySelector(tools)?.textContent).not.toContain("戻る");
    await click('.agent-document [aria-label="ビューを編集"]');
    await click(".editor-remove");
    expect(writes).toHaveLength(1);
    await click(".editor-dialog .editor-remove");
    expect(writes[1]).toEqual({id:"one",revision:"next",previous:file.path,view:undefined});
    expect(document.querySelector(".view-library")).not.toBeNull();
  } finally {view.dispose();}
});

test("Solid Bot panel confirms the displayed pending signal, retains errors and follows its handled update",async()=>{
  const event={id:"reply",at:100,kind:"reply",note:"Choose a day",item:"question",itemKind:"question",task:null,thread:null,answer:"Today"} as const;
  const snapshots:unknown[]=[];
  let closed=false;
  const view=panelHarness({
    agentEvents:async()=>({events:[{id:"reply",kind:"reply",received:100,title:"Answer",pendingSignal:!closed,
      handled:closed ? 200 : undefined,status:null,notice:null,runMode:null}]}),
    agentSignal:async()=>({event,related:[{id:"job",title:"Follow up",thread:"old"}]}),
    closeAgentSignal:async input=>{
      snapshots.push(input);
      if (snapshots.length===1) throw Error("offline");
      closed=true;
      view.changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"tasks",agent:"one"}}));
    },
  });
  const {click,document,settle}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");await click(".dock-toggle");await click(".event-line");
    expect(document.querySelector(".review-signal")?.textContent).toContain("Today");
    expect(document.querySelector(".signal-tasks button")?.textContent).toContain("Follow up");
    await click(".event-detail > button");await click(".event-detail dialog button");
    expect(snapshots).toHaveLength(0);
    await click(".event-detail > button");await click(".event-detail dialog button:last-child");
    expect(document.querySelector(".event-detail [role=alert]")?.textContent).toContain("offline");
    await click(".event-detail > button");await click(".event-detail dialog button:last-child");
    expect(snapshots).toEqual([{agent:"one",event},{agent:"one",event}]);
    expect(document.querySelector(".event-line")?.textContent).toContain("対応済み");
    expect(document.querySelector(".event-detail")).toBeNull();
  } finally {view.dispose();}
});

test("Solid Bot panel shares the active chat approval action and drops it when the chat closes",async()=>{
  const saves:unknown[]=[];
  const view=panelHarness({setChatApproval:async input=>{saves.push(input);}});
  const {click,document,settle}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");await click(".agent-settings");
    expect(document.querySelector(".agent-permission .approval-trigger")?.getAttribute("data-approval")).toBe("ask");
    Object.assign(document.querySelector(".agent-permission .approval-picker")!,{hidePopover(){}});
    await click('.agent-permission button[data-approval=autoReview]');
    expect(saves).toEqual([{scope:"agent",id:"one",thread:"b",previous:"ask",mode:"autoReview"}]);
    await click(".dock-toggle");await click('.agent-section[aria-label="ファイル"]');
    await click(".agent-settings");
    expect(document.querySelector(".agent-permission .approval-trigger")).toBeNull();
  } finally {view.dispose();}
});

test("Solid transcription dock cancels only the active recording from another screen and prevents duplicate requests",async()=>{
  const calls:unknown[]=[];
  const pending=Promise.withResolvers<void>();
  let transcribing=true;
  const view=panelHarness({
    activity:async()=>({summaries:[],titles:{a:"Meeting"},job:transcribing ? {phase:"transcribing",meeting:"a",recording:"r"} : undefined}),
    cancel:async input=>{calls.push(input);if (calls.length===1) await pending.promise;},
  });
  const {click,document,settle,changes}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");
    expect(document.querySelector(".dock-meeting")?.textContent).toContain("Meeting");
    const cancel=document.querySelector<HTMLButtonElement>(".cancel-transcription")!;
    cancel.click();cancel.click();await settle();
    expect(calls).toEqual([{recording:"r"}]);
    pending.reject(Error("offline"));await settle();
    expect(document.querySelector(".recording-dock [role=alert]")?.textContent).toContain("offline");
    await click(".cancel-transcription");
    expect(calls).toHaveLength(2);
    transcribing=false;
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"recordingStatus",id:"a"}}));await settle();
    expect(document.querySelector(".cancel-transcription")).toBeNull();
  } finally {view.dispose();}
});

test("Solid recording notices link permission checks to Settings only for relevant failures",async()=>{
  const view=settingsHarness({
    meeting:async({id})=>({...detail(id),errors:[{id:"disk",message:"storage"},{id:"mic",message:"microphone",checkAccess:true}]}),
    record:async()=>{throw Error("input denied");},capture:async()=>{throw Error("capture denied");},
  });
  const {click,document,settle}=view;
  try {
    await settle(12);await click(".meeting-row .row");
    const notices=document.querySelectorAll(".meeting-preview > [role=alert]");
    expect(notices[0]?.querySelectorAll("button")).toHaveLength(1);
    expect(notices[1]?.querySelectorAll("button")).toHaveLength(2);
    await click("#capture");await click("#action");
    const errors=Array.from(document.querySelectorAll("main > [role=alert]"));
    expect(errors.map(item=>item.textContent)).toEqual([expect.stringContaining("capture denied"),expect.stringContaining("input denied")]);
    for (const error of errors) expect(error.querySelector("button")?.textContent).toBe("アクセス権を確認");
    await click("main > [role=alert] button");
    expect(document.querySelector('.settings-pages nav [aria-current]')?.getAttribute("data-page")).toBe("permissions");
  } finally {view.dispose();}
});

test("Solid Bot panel keeps chat access enabled for a tool restricted only in package tasks",async()=>{
  const view=panelHarness({agentProfile:async()=>({...storedBot,bundle:{skills:[],tools:{denied:[],workers:{denied:["get_meeting_transcript"]}}}})});
  const {click,document,settle}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");await click(".agent-settings");await click("[data-detail=tools]");
    expect(document.querySelector(".worker-tools header")?.textContent).toContain("チャット · 4/4");
    const row=document.querySelector('.worker-tools [aria-description="get_meeting_transcript"]')!;
    const toggle=row.querySelector<HTMLInputElement>("input")!;
    expect(toggle.checked).toBe(true);
    expect(toggle.disabled).toBe(false);
    expect(row.textContent).toContain("パッケージによりタスクでは利用不可");
  } finally {view.dispose();}
});

test("Solid Bot model autosave uses the last accepted choice while refresh is pending",async()=>{
  const pending=Promise.withResolvers<Awaited<ReturnType<MainAPI["agentModels"]>>>();
  const saves:Parameters<MainAPI["saveAgentModels"]>[0][]=[];
  const view=panelHarness({
    agentModels:async()=>saves.length ? pending.promise : {unattended:null,intake:null},
    saveAgentModels:async input=>{saves.push(input);return input.id;},
  });
  const {window,document,click,settle}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");await click(".agent-settings");
    const panel=document.querySelector(".agent-dock .chat-model-popup")!;
    Object.assign(panel,{hidePopover(){}});
    panel.dispatchEvent(Object.assign(new window.Event("toggle"),{newState:"open"}));await settle();
    await click(".agent-dock .model-option");
    expect(saves).toHaveLength(1);
    const effort=document.querySelector<HTMLSelectElement>(".agent-dock .bot-model select")!;
    effort.value="high";effort.dispatchEvent(new window.Event("change",{bubbles:true}));await settle();
    expect(saves).toHaveLength(2);
    expect(saves[1]?.unattended?.expected).toEqual(saves[0]?.unattended?.choice);
    expect(saves[1]?.unattended?.choice?.thinking).toBe("high");
  } finally {view.dispose();}
});

test("Escape leaves Bot fields, modified shortcuts and focus outside the overlay alone",async()=>{
  const saves:string[]=[];
  const view=panelHarness({saveAgent:async input=>{saves.push(input.name);return storedBot.id;}});
  const {document,window,click,type,settle}=view;
  const name='.agent-dock [aria-label="Bot 名"]';
  const escape=(shiftKey=false)=>document.activeElement!.dispatchEvent(
    new window.KeyboardEvent("keydown",{key:"Escape",bubbles:true,cancelable:true,shiftKey}));
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");await click(".agent-settings");
    expect(document.querySelector(".agent-dock[data-overlay]")).not.toBeNull();
    document.querySelector<HTMLElement>("#sidebar-chat")!.focus();
    expect(escape()).toBe(true);
    document.querySelector<HTMLButtonElement>("#agent-panel-settings")!.focus();
    expect(escape(true)).toBe(true);
    const field=document.querySelector<HTMLInputElement>(name)!;
    field.focus();
    expect(escape()).toBe(true);
    await type(name,"Revised");
    expect(escape()).toBe(true);
    await settle();
    expect(document.activeElement===field).toBe(true);
    expect(field.value).toBe("Revised");
    expect(saves).toEqual([]);
  } finally {view.dispose();}
});

test("the Bot panel only obscures the workspace while open at narrow widths",async()=>{
  const view=panelHarness({});
  const {document,window,click,settle}=view;
  const page=()=>document.querySelector<HTMLElement>(".workspace-page")!;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");
    expect(page().inert).toBe(false);
    const split=page().parentElement!;
    Object.defineProperty(split,"clientWidth",{value:950,configurable:true});
    await click(".dock-toggle");
    const tab=document.querySelector<HTMLButtonElement>("#agent-panel-events")!;
    tab.focus();
    tab.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Escape",bubbles:true}));
    await settle();
    expect(document.querySelector(".agent-dock")).not.toBeNull();
    expect(page().inert).toBe(false);
    await click(".dock-toggle");
    Object.defineProperty(split,"clientWidth",{value:660});
    await click(".dock-toggle");
    expect(page().inert).toBe(true);
    await click(".agent-panel-backdrop");
    expect(page().inert).toBe(false);
  } finally {view.dispose();}
});

test("Solid Bot panel dismisses an overlay with Escape and never launches an app on navigation or catalog refresh",async()=>{
  const launches:unknown[]=[];
  const app={name:{ja:"Local",en:"Local"},path:"views/app",command:"npm run dev"};
  let revision=0;
  const view=panelHarness({
    agentHome:async()=>({views:[app],revision:String(++revision),conflicts:[]}),
    launchAgentView:async input=>{launches.push(input);},
  });
  const {window,document,click,settle}=view;
  try {
    await settle();await click("#sidebar-chat");await click(".agent-sidebar-row button");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"b",metaKey:true,shiftKey:true}));await settle();
    expect(document.querySelector(".agent-dock[data-overlay]")).not.toBeNull();
    expect(document.querySelector<HTMLElement>(".workspace-page")?.inert).toBe(true);
    window.dispatchEvent(new window.KeyboardEvent("keydown",{key:"Escape"}));await settle();
    expect(document.querySelector<HTMLElement>(".workspace-page")?.inert).toBe(false);
    expect(document.activeElement?.classList.contains("dock-toggle")).toBe(true);
    await click('.agent-section[aria-label="ファイル"]');
    await click('.view-library-tools [aria-label="再読込"]');
    expect(launches).toBeEmpty();
    expect(document.querySelectorAll(".view-row button")).toHaveLength(2);
    await click(".view-select");
    expect(launches).toEqual([{id:"one",path:"views/app",revision:"2"}]);
    await click(".agent-crumb");
    expect(document.querySelector(".main-chat")).not.toBeNull();
    expect(launches).toHaveLength(1);
  } finally {view.dispose();}
});

test("Solid breadcrumbs skip the nested menu in an empty workspace and retry a failed lookup",async()=>{
  let reads=0;
  const view=mainHarness({projectMeetings:async()=>{
    if (++reads===1) throw Error("busy");
    return {items:[],more:false};
  }});
  const {document,window,settle}=view;
  try {
    await settle(10);
    expect(reads).toBe(0);
    const popup=document.querySelector(".breadcrumbs .crumb-menu")!;
    popup.dispatchEvent(Object.assign(new window.Event("toggle"),{newState:"open"}));await settle();
    expect(popup.querySelector("[role=alert]")?.textContent).toContain("busy");
    popup.querySelector<HTMLButtonElement>("[role=alert] button")!.click();await settle();
    expect(reads).toBe(2);
    expect(popup.querySelector(".crumb")).toBeNull();
    expect(popup.querySelector("button.row")?.textContent).toBe("ワークスペース");
  } finally {view.dispose();}
});

test("Solid breadcrumbs follow the workspace, project and meeting without querying closed menus",async()=>{
  const project={id:"design",name:"Design",instructions:""};
  const reads:unknown[]=[];
  const view=settingsHarness({
    overview:async()=>projectOverview([project]),
    recents:async()=>({projects:[],meetings:[entry("a")]}),
    meeting:async({id})=>({...detail(id),meeting:{...entry(id),note:"",title:id==="a" ? "Review":" "},
      metadata:{projectId:id==="a" ? "design":null,participants:"",favorite:false,trashed:false}}),
    projectActivity:async()=>{reads.push("activity");return [];},
    projectMeetings:async input=>{reads.push(input);return {items:[{id:"b",title:"Next",date:1}],more:false};},
  });
  const {document,click,window,settle}=view;
  Object.assign(window.HTMLElement.prototype,{hidePopover(){}});
  const path=()=>document.querySelector(".breadcrumbs")?.textContent;
  try {
    await settle(10);
    expect(path()).toBe("ワークスペース");
    await click(".breadcrumbs .path");
    expect(document.querySelector(".workspace-overview")?.textContent).toContain("Design");
    await click(".workspace-overview .recent-meeting");
    expect(path()).toBe("ワークスペース/Design/Review");
    expect(reads).toBeEmpty();
    const popup=document.querySelector(".breadcrumbs > .crumb:last-child .crumb-menu")!;
    popup.dispatchEvent(Object.assign(new window.Event("toggle"),{newState:"open"}));await settle();
    expect(reads).toEqual([{id:"design",offset:0,day:undefined}]);
    await click(".breadcrumbs .project-meetings button");
    expect(path()).toBe("ワークスペース/新しいミーティング");
    await click('.window-navigation [aria-label="戻る"]');
    await click(".breadcrumbs > .crumb:nth-of-type(2) > button");
    expect(path()).toBe("ワークスペース/Design");
    expect(document.querySelector(".projects .project-heading")?.textContent).toBe("Design");
  } finally {view.dispose();}
});

test("Solid project search distinguishes a real Unassigned project from the virtual list",async()=>{
  const view=mainHarness({
    readLibraryPage:async({filter})=>({version:1,snapshot:{items:[],more:false,
      projects:{items:filter.query ? [{id:"one",name:"Unassigned",matchText:"assigned"}]:[],more:false}}}),
  });
  const {document,window,settle}=view;
  try {
    await settle(10);view.setLanguage("en");await settle();
    const input=document.querySelector<HTMLInputElement>("#search")!;
    input.value="assigned";input.dispatchEvent(new window.Event("input",{bubbles:true}));
    await settle(220);
    const result=document.querySelector("#meeting-results button.row")!;
    expect(result.textContent).toBe('"Unassigned"');
    expect(result.getAttribute("aria-description")).toBe('"Unassigned"');
  } finally {view.dispose();}
});

test("Solid regeneration preserves the prompt and disables both submission and model selection during review",async()=>{
  const review=Promise.withResolvers<Awaited<ReturnType<MainAPI["reviewSummaryImages"]>>>();
  const model={provider:"test",model:"summary"};
  const view=botHarness({
    meeting:async({id})=>({...detail(id),documents:{summary:"v",canvas:null}}),
    document:async()=>({current:"v",currentVersion:"v",body:"updated",history:[{id:"v",origin:"編集",created:1}]}),
    overview:async()=>({...projectOverview([]),generation:{summaryStyle:"brief",summaryConfigured:true,summaryModel:model,chatConfigured:true,summaryImages:false}}),
    models:async()=>[model,{provider:"test",model:"other"}],reviewSummaryImages:()=>review.promise,
  });
  const {click,settle,document,type}=view;
  try {
    await settle(10);await click(".meeting-row .row");await click('[aria-keyshortcuts="Meta+1"]');
    await click(".summary-generation > button");
    const submit=".summary-composer .actions button:last-child";
    const check=(busy:boolean)=>{
      for (const selector of [submit,".summary-composer .chat-model"])
        expect(document.querySelector<HTMLButtonElement>(selector)!.disabled).toBe(busy);
      expect(document.querySelector<HTMLTextAreaElement>(".summary-composer textarea")!.value).toBe("keep these instructions");
      expect(document.querySelector(".summary-composer")?.textContent).toContain("キャンセル");
    };
    await type(".summary-composer textarea","keep these instructions");
    check(false);await click(submit);check(true);
    review.reject(Error("offline"));await settle();check(false);
  } finally {view.dispose();}
});

test("Solid review shortcuts only refresh on conversation changes and preserve the destination across late reads",async()=>{
  const item={thread:"a",target:{id:"m"},title:"Review",label:"Meeting",updated:1,archived:false};
  const late=Promise.withResolvers<typeof item[]>();
  const opened:unknown[]=[];
  let reads=0;
  const view=settingsHarness({
    pendingChatReviews:async()=>++reads===1 ? late.promise : reads===2 ? [item] : [],
    mainChat:async location=>{opened.push(location);return {workspace:"workspace",configured:true,detached:false,location};},
  });
  const {document,changes,click,settle}=view;
  const change=(kind:string)=>changes.dispatchEvent(new CustomEvent("changed",{detail:{kind,target:item.target,thread:item.thread}}));
  try {
    await settle(10);
    change("preferences");await settle();
    expect(reads).toBe(1);
    change("conversation");change("conversation");await settle();
    late.resolve([]);await settle();
    expect(reads).toBe(2);
    expect(document.querySelector(".review-shortcut")?.getAttribute("aria-label")).toBe("確認待ちの会話：1件");
    const panel=document.querySelector(".review-shortcuts")!;
    Object.assign(panel,{hidePopover(){}});
    expect(panel.querySelector("button")?.getAttribute("aria-description")).toBe("Meeting · Review");
    await click(".review-shortcuts button");
    expect(opened).toEqual([expect.objectContaining({id:"m",thread:"a"})]);
    change("conversation");await settle();
    expect(document.querySelector(".review-shortcut")).toBeNull();
  } finally {view.dispose();}
});

test("Solid update action follows the latest status and only checks for updates on click",async()=>{
  const late=Promise.withResolvers<"available">();
  let reads=0,checks=0;
  const view=settingsHarness({
    updateStatus:async()=>++reads===1 ? late.promise : reads===2 ? "ready" : "idle",
    checkForUpdates:async()=>{checks++;throw Error("offline");},
  });
  const {document,changes,click,settle}=view;
  try {
    await settle();
    changes.dispatchEvent(new Event("updateChanged"));await settle();
    late.resolve("available");await settle();
    expect(document.querySelector(".app-update")?.textContent).toBe("再起動して更新");
    expect(checks).toBe(0);
    await click(".app-update");
    expect(checks).toBe(1);
    expect(document.querySelector(".toast")?.textContent).toContain("offline");
    changes.dispatchEvent(new Event("updateChanged"));await settle();
    expect(document.querySelector(".app-update")).toBeNull();
  } finally {view.dispose();}
});

test("Solid receives a Bot link at launch and on notification without replacing an open Settings dialog",async()=>{
  let reads=0;
  const view=panelHarness({takeAgentChat:async()=>{reads++;return storedBot.id;}});
  const {document,changes,click,settle}=view;
  try {
    await settle(16);
    expect(document.querySelector(".agent-crumb")?.textContent).toContain(storedBot.name);
    await click('.window-navigation [aria-label="戻る"]');
    await click('.window-navigation [aria-label="設定"]');
    changes.dispatchEvent(new Event("agentChatPending"));await settle();
    expect(document.querySelector(".settings-dialog[open]")).toBeTruthy();
    expect(document.querySelector(".agent-crumb")).toBeNull();
    await click(".settings-dialog > .session button");
    changes.dispatchEvent(new Event("agentChatPending"));await settle(12);
    expect(reads).toBe(3);
    expect(document.querySelector(".agent-crumb")?.textContent).toContain(storedBot.name);
  } finally {view.dispose();}
});

const pendingAudio={id:"a",title:"Visit",recording:"first",created:1,
  failure:{status:"failed",attempt:"failed-run",locale:"ja-JP",languageDetection:"off",stallMinutes:2}} as const;

test("Solid activity refreshes only for tracked meetings and ignores late replies",async()=>{
  const late=Promise.withResolvers<Awaited<ReturnType<MainAPI["activity"]>>>();
  let reads=0;
  const view=mainHarness({activity:async()=>++reads===2 ? late.promise : {
    titles:{b:"Background"},summaries:[],transcriptionNotice:{...pendingAudio,title:"Visit "+reads},
  }});
  const {changes,document,settle}=view;
  const change=(detail:unknown)=>changes.dispatchEvent(new CustomEvent("changed",{detail}));
  try {
    await settle();
    change({kind:"meeting",id:"other"});
    change({kind:"canvas",id:"b"});
    await settle();
    expect(reads).toBe(1);
    change({kind:"meetings",ids:["other","b"]});
    await settle();
    expect(reads).toBe(2);
    change({kind:"meeting",id:"a"});
    await settle();
    late.resolve({titles:{},summaries:[]});
    await settle();
    expect(document.querySelector(".active-job .return")?.textContent).toContain("Visit 3");
  } finally {view.dispose();}
});

test("Solid transcription notice and dashboard open the failed session, dismissal preserves the manual retry",async()=>{
  const dismissed:string[]=[],requests:unknown[]=[];
  const launch=Promise.withResolvers<void>();
  const view=settingsHarness({
    activity:async()=>({titles:{},summaries:[],transcriptionNotice:dismissed.length ? undefined : pendingAudio}),
    pendingRecordings:async()=>({items:[pendingAudio],more:false}),
    dismissTranscription:async({attempt})=>{dismissed.push(attempt);},
    meeting:async({id})=>({...detail(id),recordings:["first","second"].map((key,index)=>({
      id:key,created:index+1,audio:true,interrupted:false,revisions:[],failure:index ? undefined : pendingAudio.failure,
    }))}),
    transcribe:async input=>{requests.push(input);await launch.promise;},
  });
  const {document,changes,click,settle}=view;
  try {
    await settle(12);
    for (const selector of [".active-job .return",".pending-recording .row"]) {
      await click(selector);
      expect(document.querySelector<HTMLSelectElement>('select[aria-label="開始日時を選択"]')?.value).toBe("first");
      expect(document.querySelector(".transcript-actions")?.textContent).toContain("再試行");
      await click('.window-navigation [aria-label="戻る"]');
    }
    await click(".active-job button:last-child");
    expect(dismissed).toEqual(["failed-run"]);
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"pending"}}));await settle();
    expect(document.querySelector(".active-job .return")).toBeNull();
    expect(requests).toBeEmpty();
    const button=document.querySelector<HTMLButtonElement>(".pending-recording button:last-child")!;
    button.click();button.click();await settle();
    expect(button.disabled).toBe(true);
    expect(requests).toEqual([{id:"a",recording:"first",retryAttempt:"failed-run"}]);
    launch.resolve();await settle();
  } finally {view.dispose();}
});

test("Solid pending recordings restart at page one when the last row disappears and ignore unrelated changes",async()=>{
  const reads:number[]=[];
  const view=settingsHarness({pendingRecordings:async({offset})=>{
    reads.push(offset);
    if (reads.length===1) throw Error("busy");
    return offset && reads.length>3 ? {items:[],more:false}
      : {items:[{...pendingAudio,title:offset ? "Older":"Newer"}],more:!offset};
  }});
  const {document,click,changes,settle}=view;
  try {
    await settle(10);
    expect(document.querySelector(".home [role=alert]")?.textContent).toContain("busy");
    await click(".home [role=alert] button");
    await click(".home .paging button:last-child");
    expect(document.querySelector(".pending-recording")?.textContent).toContain("Older");
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"conversation",target:{id:"a"}}}));await settle();
    expect(reads).toEqual([0,0,10]);
    changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"pending"}}));await settle();
    expect(reads).toEqual([0,0,10,10,0]);
    expect(document.querySelector(".pending-recording")?.textContent).toContain("Newer");
    expect(document.querySelector<HTMLButtonElement>(".home .paging button")?.disabled).toBe(true);
  } finally {view.dispose();}
});

test("Solid meeting info protects label revisions, IME entries and participant drafts across refreshes",async()=>{
  const edits:unknown[]=[];
  let metadata={favorite:false,trashed:false,participants:"A、B",projectId:null,
    labels:{description:"before",tags:["ABC"],revision:"v1"}};
  const view=botHarness({
    meeting:async({id})=>({...detail(id),metadata}),
    organize:async input=>{edits.push(input);},
  });
  const {click,type,document,window,changes,settle}=view;
  const field=(selector:string)=>document.querySelector<HTMLInputElement>(selector)!;
  const save=".editor-dialog-actions button.primary";
  const refresh=async()=>{changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"meeting",id:"a"}}));await settle();};
  try {
    await settle(10);await click(".meeting-row .row");
    window.dispatchEvent(new window.KeyboardEvent("keydown",{metaKey:true,key:"6"}));await settle();
    await click(".meeting-labels button");
    await type("#meeting-tag","ＡＢＣ");
    expect(field(save).disabled).toBe(true);
    await type("#meeting-tag","追加");
    field("#meeting-tag").dispatchEvent(new window.KeyboardEvent("keydown",{key:"Enter",bubbles:true,isComposing:true}));
    await settle();
    expect(field("#meeting-tag").value).toBe("追加");
    await type('[name="description"]',"Draft");
    metadata={...metadata,labels:{...metadata.labels,revision:"v2",description:"new"}};
    await refresh();
    expect(field('[name="description"]').value).toBe("Draft");
    expect(field(save).disabled).toBe(true);
    await click(".label-conflict button");
    await click(".meeting-labels button");
    expect(field('[name="description"]').value).toBe("new");
    await type("#meeting-tag","次");await click(save);
    expect(edits).toEqual([{id:"a",labels:{description:"new",tags:["ABC","次"],expected:"v2"}}]);
    await click(".meeting-participants button");
    await click(".participant-fields > div button");
    await click(".add-participant");
    await type(".participant-fields > div:nth-child(2) input"," C ");
    await click(save);
    expect(edits[1]).toEqual({id:"a",participants:"B\nC",expectedParticipants:"A、B"});
    await click(".meeting-participants button");
    await type(".participant-fields input","local");
    metadata={...metadata,participants:"remote"};await refresh();
    expect(field(".participant-fields input").value).toBe("local");
    expect(field(save).disabled).toBe(true);
    expect(edits).toHaveLength(2);
  } finally {view.dispose();}
});

test("Solid meeting info uses the current project and prevents trash during recording",async()=>{
  const writes:unknown[]=[];
  let active=true;
  const view=settingsHarness({
    overview:async()=>projectOverview([{id:"p",name:"Project",instructions:""}]),
    meeting:async({id})=>({...detail(id),metadata:{favorite:false,trashed:false,participants:"",projectId:"p"}}),
    activity:async()=>({summaries:[],titles:{},job:active ? {meeting:"a",recording:"r",phase:"recording"}:undefined}),
    organize:async input=>{writes.push(input);if ("projectId" in input) throw Error("conflict");},
  });
  const {document,click,settle,changes}=view;
  try {
    await settle(10);await click(".meeting-row .row");await click(".meeting-project");
    expect(document.querySelector('[aria-keyshortcuts="Meta+6"]')?.getAttribute("aria-selected")).toBe("true");
    await click(".info-shortcuts button:last-child");
    await click(".project-membership input");
    expect(document.querySelector(".meeting-info [role=alert]")?.textContent).toContain("conflict");
    expect(document.querySelector<HTMLInputElement>(".project-membership:last-child input")!.checked).toBe(true);
    expect(document.querySelector<HTMLButtonElement>(".trash-meeting")!.disabled).toBe(true);
    active=false;changes.dispatchEvent(new CustomEvent("changed",{detail:{kind:"recordingStatus"}}));await settle();
    await click(".trash-meeting");
    expect(writes).toEqual([{id:"a",favorite:true},{id:"a",expectedProjectId:"p",projectId:null},{id:"a",trashed:true}]);
  } finally {view.dispose();}
});

test("Solid window shortcuts open a meeting, personal chat and Settings and respect modal dialogs",async()=>{
  const view=settingsHarness();
  const {window,document,settle}=view;
  const key=async(key:string,meta=false)=>{window.dispatchEvent(new window.KeyboardEvent("keydown",{key,metaKey:meta,ctrlKey:!meta}));await settle(10);};
  try {
    await settle(10);
    await key("1");expect(document.querySelector(".meeting-title")).toBeTruthy();
    await key("3");expect(document.querySelector(".main-chat")).toBeTruthy();
    await key(",",true);expect(document.querySelector(".settings-dialog[open]")).toBeTruthy();
    await key("0");expect(document.querySelector(".main-chat")).toBeTruthy();
  } finally {view.dispose();}
});
