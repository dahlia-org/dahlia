import { createEffect, createSignal, onCleanup, Show } from "solid-js";
import { preferredThread } from "../../contract/assistant";
import type { ChatLocation } from "../../contract/chat-window";
import { SideDock } from "../dock/SideDock";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { latestRequest } from "../workspace-changes";
import { chatPrefix } from "./draft-text";
import { MainChat, NewPersonalChat } from "./MainChat";
import "./dock.css";

type Props=Pick<Parameters<typeof MainChat>[0],"api"|"changes"|"workspace"|"publish"> & {expand:(location:ChatLocation)=>void};
const target={id:"",scope:"personal"} as const;

export function ChatDock(props:Props) {
  const t=createTranslator();
  const [location,select]=createSignal<ChatLocation>();
  const [error,fail]=createSignal("");
  const request=latestRequest();
  function load() {
    fail("");
    void request.run(async()=>{
      const saved=localStorage.getItem(chatPrefix(target,props.workspace));
      return saved ?? preferredThread(await props.api.conversations(target));
    },thread=>select({...target,thread}),reason=>fail(requestError(reason)));
  }
  onCleanup(()=>request.cancel());
  createEffect(()=>true,load);
  return <SideDock kind="chat" label={t("個人チャット")}>
    <Show when={error()}><p role="alert">{error()} <button onClick={load}>{t("再試行")}</button>
      <NewPersonalChat changes={props.changes} select={next=>{fail("");select(next);}}/></p></Show>
    <Show when={location()} keyed fallback={!error() && <p role="status">{t("読み込み中…")}</p>}>{current=>
      <MainChat api={props.api} workspace={props.workspace} changes={props.changes} location={current} publish={props.publish}
        select={select} expand={position=>props.expand({...current,position})}/>}
    </Show>
  </SideDock>;
}
