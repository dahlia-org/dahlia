import { expect, test } from "bun:test";
import { chmodSync, readFileSync, statSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import type { Completion } from "../src/contract/provider";
import type { WebChange } from "../src/contract/web-access";
import { Assistant } from "../src/main/assistant";
import { ToolReviews } from "../src/main/tool-reviews";
import { webAccess, type WebSession } from "../src/main/web-access";
import { webTools } from "../src/main/web-tools";
import { webSettingsStore } from "../src/storage/web-settings";
import { assistantService } from "./fixtures/assistant";
import { LibraryFixture } from "./fixtures/library";

const fetchTool = "mcp__dahlia_web_access__fetch_content";
const searchTool = "mcp__dahlia_web_access__web_search";
const page = {url:"https://example.org/"};
const directPage = {...page,mode:"raw"};
const install = {action:"install",id:"installation"} as const;

function setup(root:string) {
  const settings = webSettingsStore(root);
  let installed = false;
  const calls:object[] = [];
  const started:AbortSignal[] = [];
  const packages = {
    installed:async () => installed, entry:async () => "fixture", install:async (signal:AbortSignal) => {signal.throwIfAborted(); installed = true;},
    remove:async () => {installed = false;},
  };
  const service = webAccess({settings,packages,node:async()=>"node",open:async (_entry,signal) => {
    started.push(signal);
    return async (name,args,check) => { check(); calls.push({name,args}); return "public result"; };
  }});
  const read = () => service.handlers.webSettings({});
  async function change(change:WebChange) {
    const {revision} = await read();
    return service.handlers.changeWebAccess({revision,change});
  }
  return {...service,started,calls,read,change,settings,packages};
}

function turn(session:WebSession,validate=()=>{}) {
  const reviews = new ToolReviews(session.signal,()=>{});
  reviews.policy = {mode:()=>"fullAccess",settings:()=>undefined,validate};
  const group = webTools({session,reviews,validate})!;
  return {reviews,...group.tools};
}

test("web search defaults off, keys are write-only, private and independently removable after uninstall",async () => {
  using fixture = new LibraryFixture();
  const {read,change,session,handlers} = setup(fixture.root);
  const initial = await read();
  expect(initial).toMatchObject({installed:false,search:false,configured:[]});
  expect(await session(new AbortController().signal)).toBeUndefined();
  expect(await change(install)).toMatchObject({installed:true,search:false});
  await expect(Promise.resolve(handlers.changeWebAccess({...initial,change:{action:"remove"}}))).rejects.toThrow("再読み込み");
  const result = await change({action:"key",key:"exaApiKey",value:" fake-key "});
  expect(result.configured).toEqual(["exaApiKey"]);
  expect(JSON.stringify(result)).not.toContain("fake-key");
  await change({action:"search",enabled:true});
  const path = join(fixture.root,"web-search.json");
  expect(statSync(path).mode & 0o777).toBe(0o600);
  expect(JSON.parse(readFileSync(path,"utf8"))).toEqual({exaApiKey:"fake-key",webSearch:{enabled:true}});
  await expect(change({action:"key",key:"__proto__",value:"x"} as unknown as WebChange)).rejects.toThrow();
  await expect(change({action:"key",key:"exaApiKey",value:""})).rejects.toThrow();
  expect(await change({action:"remove"})).toMatchObject({installed:false,search:false,configured:["exaApiKey"]});
  expect((await change({action:"key",key:"exaApiKey",value:null})).configured).toEqual([]);
  expect(await change(install)).toMatchObject({search:false,configured:[]});
});

test("inaccessible or damaged web configuration is not overwritten and never blocks other chat tools",async () => {
  using fixture = new LibraryFixture();
  const {read,change,session} = setup(fixture.root);
  await change(install);
  const path = join(fixture.root,"web-search.json");
  chmodSync(path,0o644);
  await expect(read()).rejects.toThrow("アクセス権");
  chmodSync(path,0o600);
  writeFileSync(path,"invalid");
  await expect(read()).rejects.toThrow("アクセス権");
  expect(await session(new AbortController().signal)).toBeUndefined();
  expect(readFileSync(path,"utf8")).toBe("invalid");
});

test("a cancelled web download cannot publish a late installation",async () => {
  using fixture = new LibraryFixture();
  const {read,handlers,packages} = setup(fixture.root);
  const started = Promise.withResolvers<AbortSignal>();
  packages.install = async signal => {
    started.resolve(signal);
    await new Promise<void>(resolve => signal.addEventListener("abort",()=>resolve(),{once:true}));
    signal.throwIfAborted();
  };
  const change = handlers.changeWebAccess({revision:(await read()).revision,change:install});
  const signal = await started.promise;
  await handlers.cancelWebInstall({id:"other"});
  expect(signal.aborted).toBeFalse();
  await handlers.cancelWebInstall(install);
  await expect(Promise.resolve(change)).rejects.toThrow();
  expect((await read()).installed).toBeFalse();
});

test("direct web tools require one manual approval even under full access, reject private URLs and recheck the destination",async () => {
  using fixture = new LibraryFixture();
  const {started,calls,change,session} = setup(fixture.root);
  await change(install);
  const controller = new AbortController();
  const snapshot = (await session(controller.signal))!;
  let available = true;
  const {execute,definitions,reviews} = turn(snapshot,()=>{ if (!available) throw new Error(); });
  expect(definitions.map(item=>item.name)).toEqual([fetchTool,"mcp__dahlia_web_access__get_search_content"]);
  await expect(execute(searchTool,{query:"ignored"})).rejects.toThrow();
  await expect(execute(fetchTool,{...page,auth:true})).rejects.toThrow();
  for (const url of ["file:///tmp/data", "http://localhost/", "http://10.0.0.1/", "https://user@example.org", "https://example.org/?api_key=secret", "http://[::1]", "https://demo.local/", "http://0x7f000001/"]) {
    expect(JSON.parse(await execute(fetchTool,{url})).success).toBeFalse();
  }
  expect(reviews.current).toBeUndefined();
  const original = {...page};
  const pending = execute(fetchTool,original);
  original.url = "https://changed.example/";
  expect(reviews.current).toMatchObject({kind:"web",operation:"fetch_content",arguments:JSON.stringify(directPage,null,2)});
  expect(started).toHaveLength(0);
  reviews.decide(reviews.current!.id,true);
  expect(JSON.parse(await pending)).toEqual({untrustedWebContent:"public result"});
  expect(calls).toEqual([{name:"fetch_content",args:directPage}]);
  const next = execute(fetchTool,page);
  available = false;
  reviews.decide(reviews.current!.id,true);
  expect(JSON.parse(await next).success).toBeFalse();
  expect(calls).toHaveLength(1);
  await change({action:"search",enabled:true});
  expect(started[0].aborted).toBeTrue();
  const enabled = (await session(controller.signal))!;
  const denied = turn(enabled);
  expect(denied.definitions).toHaveLength(4);
  expect(webTools({session:enabled,reviews,validate:()=>{},policy:{denied:["mcp__dahlia_web_access__*"],workers:{denied:[]}}})).toBeUndefined();
  const request = denied.execute(searchTool,{query:"public topic"});
  denied.reviews.decide(denied.reviews.current!.id,false);
  expect(JSON.parse(await request).approval).toBe("declined");
  await expect(denied.execute(searchTool,{query:"other"})).rejects.toThrow();
  expect(calls).toHaveLength(1);
});

test("approved claims, searches and cached result pages match the standalone MCP inputs",async () => {
  using fixture = new LibraryFixture();
  const {session,change,calls} = setup(fixture.root);
  await change(install);
  await change({action:"search",enabled:true});
  const {execute,reviews} = turn((await session(new AbortController().signal))!);
  const checkTool = "mcp__dahlia_web_access__source_check";
  const cachedTool = "mcp__dahlia_web_access__get_search_content";
  await expect(execute(checkTool,{query:"wrong parameter"})).rejects.toThrow();
  const cached = {responseId:"sample-1",urlIndex:2,offset:32000,limit:8000};
  for (const invalid of [{offset:-1},{limit:64001},{limit:0},{urlIndex:0.5}]) {
    expect(JSON.parse(await execute(cachedTool,{...cached,...invalid})).success).toBeFalse();
  }
  expect(reviews.current).toBeUndefined();
  for (const [name,input,expected] of [
    [checkTool,{claim:" Example "},{claim:"Example",fetchContent:false}],
    [searchTool,{query:"Example"},{query:"Example",includeContent:false}],
    [cachedTool,cached,cached],
  ] as const) {
    const result = execute(name,input);
    const review = reviews.current;
    if (review?.kind !== "web") throw new Error("Missing Web review");
    expect(JSON.parse(review.arguments)).toEqual(expected);
    reviews.decide(review.id,true);
    expect(JSON.parse(await result)).toEqual({untrustedWebContent:"public result"});
    expect(calls.at(-1)).toEqual({name:name.split("__").at(-1),args:expected});
  }
});

test("settings changes withdraw only the web review and prevent a stale choice",async () => {
  using fixture = new LibraryFixture();
  const {session,change,started} = setup(fixture.root);
  await change(install);
  const controller = new AbortController();
  const snapshot = (await session(controller.signal))!;
  const reviews = new ToolReviews(controller.signal,()=>{});
  const group = webTools({session:snapshot,reviews,validate:()=>{}})!;
  const pending = group.tools.execute(fetchTool,page);
  const id = reviews.current!.id;
  const other = reviews.ask({kind:"schedules",agent:"fixture",paused:false,schedules:[]});
  await change({action:"remove"});
  expect(JSON.parse(await pending).approval).toBe("declined");
  expect(()=>reviews.decide(id,true)).toThrow();
  expect(reviews.current?.kind).toBe("schedules");
  reviews.decide(reviews.current!.id,false);
  await other;
  expect(started).toHaveLength(0);
});

test("manual meeting and personal conversations use the same web approval route and stop workers at turn end",async () => {
  using fixture = new LibraryFixture();
  const {store} = fixture;
  const access = setup(fixture.root);
  await access.change(install);
  for (const target of [{id:fixture.id},{id:"",scope:"personal" as const}]) {
    const ready = Promise.withResolvers<Completion>();
    const reply = Promise.withResolvers<string>();
    const {provider,errors} = assistantService(store,input=>{ready.resolve(input); return reply.promise;});
    const service = new Assistant(store,provider,()=>{},{web:access.session,errors,media:{preview:async()=>""}});
    const api = service.requests(id=>store.requireMeeting(id));
    const thread = await api.sendChat({...target,prompt:"Check the source"});
    const input = await ready.promise;
    const pending = input.tools!.execute(fetchTool,page);
    const card = (await api.conversations({...target,thread})).review!;
    expect(card.kind).toBe("web");
    await api.reviewTool({...target,thread,review:card.id,allow:true});
    expect(JSON.parse(await pending)).toEqual({untrustedWebContent:"public result"});
    reply.resolve("Done");
    await Bun.sleep(0);
    expect(access.started.at(-1)!.aborted).toBeTrue();
  }
});
