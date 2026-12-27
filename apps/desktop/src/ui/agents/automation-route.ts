import { useEffect, useState } from "react";
import { escapeDirection } from "../../contract/tool-review";
import type { Client } from "../../contract/api";
import type { Thread } from "../../contract/assistant";
import type { AutomationRoute } from "../../contract/automation";
import { translate, type Message } from "../language";
import { affectsConversation, latestRequest, observeWorkspace } from "../workspace-changes";

type Place = AutomationRoute["runsIn"] | AutomationRoute["resultsTo"];
export type BotThreads = Pick<Thread,"id"|"title">[];

const places = {new:"新しい会話",home:"Bot との現在の会話",task:"タスクとして通知",inbox:"イベント受信箱",none:"送らない"} as const satisfies Record<Extract<Place,string>,Message>;

export function scheduleRecipient(assigned:boolean) {
  return translate(assigned
    ? "保存したモデルと推論強度は、Bot の既定を変更しても変わりません。"
    : "モデル未選択のため停止状態で保存します。予定を編集してモデルを選び、共有を許可してから再開してください。");
}

export const scheduleRoute:AutomationRoute = {runsIn:"new",resultsTo:"task"};
export const intakeRoute:AutomationRoute = {runsIn:"new",resultsTo:"inbox"};

export const placeKey = (place:Place) => typeof place==="string" ? place : `thread:${place.thread}`;
export const parsePlace = (key:string):Place => key.startsWith("thread:") ? {thread:key.slice(7)} : key as Extract<Place,string>;

export function sameRoute(left?:AutomationRoute,right?:AutomationRoute) {
  if (!left || !right) return left===right;
  return placeKey(left.runsIn)===placeKey(right.runsIn) && placeKey(left.resultsTo)===placeKey(right.resultsTo);
}

export function threadTitle(threads:BotThreads | undefined,thread:string) {
  const found = threads?.find(item=>item.id===thread);
  if (!found) return translate(threads ? "見つからない会話" : "読み込み中…");
  const title=found.title.replace(/\p{Bidi_Control}/gu,escapeDirection) || translate("新しい会話");
  const short=thread.slice(0,8);
  const id=threads?.some(item=>item.id!==thread && item.id.startsWith(short)) ? thread : short;
  return translate("会話「{0}」 · {1}",title,id);
}

export function placeLabel(place:Place,threads?:BotThreads) {
  if (typeof place!=="string") return threadTitle(threads,place.thread);
  return translate(places[place]);
}

export function routeLabel(route:AutomationRoute,threads?:BotThreads) {
  const label=(place:Place)=>typeof place==="string" ? placeLabel(place) : `\u2068${placeLabel(place,threads)}\u2069`;
  return translate("{0}で実行 → {1}",label(route.runsIn),label(route.resultsTo));
}

export function routeSharing(route:AutomationRoute,model:string) {
  return route.runsIn==="new"
    ? translate("Bot の SOUL.md、MEMORY.md の先頭200行、スキルを {0} に送ることを許可します。",model)
    : translate("Bot の SOUL.md、MEMORY.md の先頭200行、スキルと、実行先の会話の履歴を {0} に送ることを許可します。履歴は指示ではなく参考情報として扱います。",model);
}

export function useBotThreads(api:Pick<Client,"conversations">,changes:EventTarget,agent:string) {
  const [threads,receive] = useState<BotThreads>();
  useEffect(()=>{
    const target = {id:agent,scope:"agent"} as const;
    const request = latestRequest();
    // Task threads belong to their task, so only direct chats with this bot are offered.
    const load = ()=>request.run(()=>api.conversations({...target,thread:""}),
      data=>receive(data.threads.filter(item=>!item.worker && !item.archived && !item.settled)),()=>receive([]));
    const stop = observeWorkspace(changes,change=>{if (affectsConversation(change,target)) void load();});
    void load();
    return ()=>{stop();request.cancel();};
  },[api,changes,agent]);
  return threads;
}
