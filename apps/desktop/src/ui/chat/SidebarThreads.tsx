import { Show } from "solid-js";
import { SquarePen } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { ChatLocation } from "../../contract/chat-window";
import { newDraftAddress } from "../../contract/chat-draft";
import { inboxQuery } from "../agents/inbox-query";
import { createTranslator } from "../language";
import { ConversationReader } from "./conversation-reader";
import { createDraftDirectory } from "./create-draft-directory";
import { chatPrefix } from "./draft-text";
import { DraftOption, ThreadPicker, type ThreadList } from "./ThreadPicker";

const personal={scope:"personal",id:""} as const;
type Props={
  api:ThreadList["api"] & Pick<Client,"conversations"|"refreshChat"|"chatDraftMarkers">;
  changes:EventTarget;workspace:string;active?:ChatLocation;threads?:ThreadList;openThread:(location:ChatLocation)=>void;
};

export function SidebarThreads(props:Props) {
  const t=createTranslator();
  const personalList=()=>!props.active || props.active.scope==="agent";
  const list=()=>props.threads?.target.scope==="agent" ? undefined : props.threads;
  const botDraft=()=>props.threads?.target.scope==="agent" && props.threads.drafts[0];
  function start() {
    const current=list();
    if (current) current.start?.();
    else props.openThread({...personal,thread:newDraftAddress()});
  }
  return <>
    <Show when={botDraft()}>{row=><div class="thread-directory">
      <DraftOption row={row()} current={props.threads?.current} disabled={!!props.threads?.disabled}
        open={()=>document.querySelector<HTMLTextAreaElement>(".main-chat .composer textarea")?.focus()}/>
    </div>}</Show>
    <Show when={list() ? !!list()?.start : personalList()}>
      <button class="thread-create" disabled={list()?.disabled} onClick={start}><SquarePen/>{t("新しい会話")}</button>
    </Show>
    <Show when={list()} keyed fallback={<Show when={personalList()}><PersonalThreads {...props}/></Show>}>{list=>
      <ThreadPicker inline {...list}/>}
    </Show>
  </>;
}

function PersonalThreads(props:Props) {
  const t=createTranslator();
  const {api,changes}=props;
  const reader=new ConversationReader(api,personal);
  const threads=inboxQuery(changes,async()=>(await reader.read(""))?.threads,
    change=>change.kind!=="preferences" && reader.invalidate(change));
  const drafts=createDraftDirectory(api,changes,personal,chatPrefix(personal,props.workspace));
  threads.watch();
  return <>
    <Show when={threads.error() || drafts.error()}>{error=><p role="alert">{error()} <button
      onClick={()=>{threads.refresh();drafts.refresh();}}>{t("再試行")}</button></p>}</Show>
    <ThreadPicker inline api={api} target={personal} threads={threads.data() ?? []} drafts={drafts.items()}
      disabled={false} open={(thread,position)=>props.openThread({...personal,thread,position})}/>
  </>;
}
