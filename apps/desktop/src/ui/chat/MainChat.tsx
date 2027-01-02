import { createSignal, onCleanup, Show } from "solid-js";
import { AppWindow } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { ChatTarget } from "../../contract/assistant";
import type { ChatLocation } from "../../contract/chat-window";
import { chatKey } from "../../contract/chat-queue";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { latestRequest, observeWorkspace, refreshMeeting } from "../workspace-changes";
import { chatPrefix } from "./draft-text";
import { newDraftAddress } from "../../contract/chat-draft";
import { watchNewChat } from "./new-chat-shortcut";
import { ChatSession } from "./ChatWindow";

type API=Parameters<typeof ChatSession>[0]["api"] & Pick<Client,"mainChat"|"openChatWindow"|"reclaimChat">;
type Props={publish?:Parameters<typeof ChatSession>[0]["publish"];api:API;changes:EventTarget;workspace:string;location:ChatLocation;expand?:(position?:number)=>void;select:(location:ChatLocation)=>void};

export function NewChat(props:Pick<Props,"changes"|"select"> & {target:ChatTarget;disabled?:boolean}) {
  const {id,scope}=props.target;
  if (scope==="agent") return null;
  const t=createTranslator();
  function start() {
    if (!props.disabled && !document.body.inert && !document.querySelector("dialog[open]")) {
      props.select({id,scope,thread:newDraftAddress()});
    }
  }
  onCleanup(watchNewChat(props.changes,start));
  return <button disabled={props.disabled} onClick={start}>{t("新しい会話")}</button>;
}

export function MainChat(props:Props) {
  const {api,changes,location}=props;
  const t=createTranslator();
  const [entry,display]=createSignal<Awaited<ReturnType<API["mainChat"]>>>();
  const [error,fail]=createSignal<{message:string;retry:()=>void}>();
  const [moving,move]=createSignal(false);
  const request=latestRequest();
  const report=(reason:unknown,retry:()=>void=load)=>fail({message:requestError(reason),retry});
  let active=true,initial=true,remembered=false;
  function load() {
    return request.run(()=>api.mainChat(location),value=>{
      if (value.workspace!==props.workspace || chatKey(value.location)!==chatKey(location)) throw Error(t("会話が見つかりません。"));
      display({...value,location});fail(undefined);
      if (!remembered && !value.detached && location.scope==="personal") {
        try {localStorage.setItem(chatPrefix(location,props.workspace),location.thread);remembered=true;}
        catch {report(t("選択した会話を記憶できません。"));}
      }
      if (initial && value.detached && !props.expand) void api.openChatWindow(location).catch(reason=>report(reason,()=>transfer(true)));
      initial=false;
    },reason=>{display(undefined);report(reason);});
  }
  let panel!:HTMLDivElement;
  async function transfer(detach:boolean) {
    if (moving() || panel.querySelector("[data-chat-busy],[data-composing]")) return;
    move(true);
    try {
      if (detach) await api.openChatWindow(location);
      else await api.reclaimChat(location);
      if (active) await load();
    } catch (reason) {report(reason,()=>transfer(detach));}
    finally {move(false);}
  }
  onCleanup(()=>{active=false;request.cancel();});
  onCleanup(observeWorkspace(changes,event=>{
    if (event.kind==="chatWindows" || event.kind==="preferences" ||
      location.scope==="agent" && event.kind==="agents" && (!event.id || event.id===location.id) ||
      !location.scope && refreshMeeting(event,location.id)) load();
  }));
  load();
  return <div ref={panel} class="panel main-chat" inert={moving()} data-chat-busy={moving() || undefined}>
    <Show when={error()}>{problem=><p role="alert">{problem().message} <button onClick={()=>problem().retry()}>{t("再試行")}</button>
      <Show when={!entry()}><NewChat target={location} changes={changes} select={props.select} disabled={moving()}/></Show></p>}</Show>
    <Show when={entry()} fallback={!error() && <p role="status">{t("読み込み中…")}</p>}>{value=>
      <Show when={!value().detached} fallback={
        <section class="details chat chat-elsewhere">
          <AppWindow/><h2>{t("この会話は別ウィンドウで開いています。")}</h2>
          <div class="actions">
            <button disabled={moving()} onClick={()=>void transfer(true)}>{t("ウィンドウを表示")}</button>
            <button disabled={moving()} onClick={()=>void transfer(false)}>{t("メインに戻す")}</button>
          </div>
          <NewChat target={location} changes={changes} select={props.select} disabled={moving()}/>
        </section>}>
        <ChatSession publish={props.publish} expand={props.expand} api={api} changes={changes} entry={value()} select={(thread,position)=>props.select({...location,thread,position})}
          detach={()=>void transfer(true)} show={view=>changes.dispatchEvent(new CustomEvent("showMain",{detail:{view,location}}))}/>
      </Show>
    }</Show>
  </div>;
}
