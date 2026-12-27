import { expect, test } from "bun:test";
import { renderToStaticMarkup } from "react-dom/server";
import type { Client } from "../src/contract/api";
import type { Schedule } from "../src/contract/tasks";
import { RouteFields } from "../src/ui/agents/RouteFields";
import { ModelCatalog } from "../src/ui/model-catalog";
import { TaskEditor } from "../src/ui/agents/TaskEditor";
import { defaultRoute, placeLabel, routeLabel, routeSharing, sameRoute } from "../src/ui/agents/automation-route";
import { initial } from "./fixtures/agent-conversation";

const threads = [{id:"t1",title:"Deal review"}];
const options = (markup:string) => [...markup.matchAll(/<option[^>]*value="([^"]+)"/g)].map(match=>match[1]);

test("automations choose one conversation for context without a delivery selector",()=>{
  const markup = renderToStaticMarkup(<RouteFields route={defaultRoute} threads={threads} legacy={false} change={()=>{}}/>);
  expect(options(markup)).toEqual(["new","home","thread:t1"]);
  expect(markup).not.toContain("結果の送り先");
});

test("a chosen chat that is no longer listed stays selected and is labeled missing",()=>{
  const route = {runsIn:{thread:"gone"}} as const;
  const markup = renderToStaticMarkup(<RouteFields route={route} threads={threads} legacy={false} change={()=>{}}/>);
  expect(markup).toContain("見つからない会話");
  expect(routeLabel(route,threads)).toBe("\u2068見つからない会話\u2069で実行");
});

test("legacy settings keep their behavior until the user opts into a route",()=>{
  const markup = renderToStaticMarkup(<RouteFields threads={threads} legacy change={()=>{}}/>);
  expect(markup).toContain("従来の動作です");
  expect(markup).toContain("実行先を設定");
  expect(markup).not.toContain("<select");
});

test("thread history is shared only when the automation runs in an existing chat",()=>{
  expect(routeSharing(defaultRoute,"Pi / model")).not.toContain("履歴");
  expect(routeSharing({runsIn:"home"},"Pi / model")).toContain("会話の履歴");
  expect(sameRoute({runsIn:{thread:"a"}},{runsIn:{thread:"a"}})).toBe(true);
  expect(sameRoute({runsIn:{thread:"a"}},{runsIn:{thread:"b"}})).toBe(false);
  expect(sameRoute(undefined,defaultRoute)).toBe(false);
});

const api = {} as Client;
const render = (value:Parameters<typeof TaskEditor>[0]["initial"]) => renderToStaticMarkup(
  <TaskEditor api={api} agent={{...initial,id:"bot"}} automatic={{provider:"Pi",model:"unattended"}} threads={threads} initial={value} close={()=>{}} saved={()=>{}}/>);

test("a new schedule asks to share the bot context with its model",()=>{
  const markup = render("new");
  expect(markup).toContain("実行先");
  expect(markup).toContain("Bot の既定を変更しても変わりません");
  expect(markup).toContain("Bot の SOUL.md、MEMORY.md の先頭200行、スキルを Pi / unattended に送ることを許可します。");
});

test("a saved schedule shows its approved model and effort in one picker",()=>{
  const markup=render({
    agent:"bot",id:"s1",trigger:"daily",minutes:540,prompt:"Brief me",due:null,enabled:true,
    destination:{provider:"fixture",model:"reasoning",thinking:"high"},route:defaultRoute,
  });
  expect(markup).toContain('aria-label="モデル：reasoning · fixture / reasoning · 高"');
  expect(markup).toContain('aria-haspopup="dialog"');
  expect(markup).not.toContain("結果の送り先");
});

test("an unchanged legacy schedule asks for no new sharing, and a manual task shows no route",()=>{
  const schedule:Schedule = {agent:"bot",id:"s1",trigger:"daily",minutes:540,prompt:"Brief me",due:null,enabled:true};
  const legacy = render(schedule);
  expect(legacy).toContain("従来の動作です");
  expect(legacy).not.toContain("SOUL.md、MEMORY.md");
  const routed = render({...schedule,destination:{provider:"Pi",model:"unattended"},route:{runsIn:"home"}});
  expect(routed).toContain("Bot との現在の会話");
  expect(routed).not.toContain("従来の動作に戻す");
  expect(routed).not.toContain("SOUL.md、MEMORY.md");
  expect(render("once")).not.toContain("実行先");
});

test("the editor cannot accept sharing until the automatic Unity destination is resolved",()=>{
  const automatic={provider:"Pi",model:"unity-test"};
  const model={...automatic,workspace:"team.cloud.databricks.com",service:"system.ai.chat"};
  for (const catalog of [undefined,[],[model]]) {
    const markup=renderToStaticMarkup(<ModelCatalog.Provider value={{catalog,error:"",retry:()=>{}}}>
      <TaskEditor api={api} agent={{...initial,id:"bot"}} automatic={automatic} initial="new" threads={threads} close={()=>{}} saved={()=>{}}/>
    </ModelCatalog.Provider>);
    expect(markup.includes(model.workspace)).toBe(!!catalog?.length);
    expect(markup.match(/<input[^>]*type="checkbox"[^>]*>/)![0].includes("disabled")).toBe(!catalog?.length);
  }
});

test("chat names cannot impersonate a built-in destination or another chat of the same name",()=>{
  const choices=["a","b"].map(id=>({id,title:"新しい会話"}));
  const labels=choices.map(({id})=>placeLabel({thread:id},choices));
  expect(new Set([...labels,placeLabel("new")]).size).toBe(3);
});
