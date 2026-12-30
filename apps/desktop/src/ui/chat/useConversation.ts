import { useEffect, useMemo, useState } from "react";
import type { ChatClient } from "../../contract/chat-window";
import { preferredThread, type ChatTarget, type Conversation } from "../../contract/assistant";
import { observeWorkspace } from "../workspace-changes";
import { ConversationReader } from "./conversation-reader";
import { earlierPage, laterPage, latest, matchedPage, type HistoryPage } from "./history";

const empty:Conversation = {threads:[],messages:[],running:false};

export function useConversation(api:ChatClient, changes:EventTarget, {id,scope}:ChatTarget, initial?:string, resolve?:(thread:string)=>void,position?:number) {
  const [thread, select] = useState(initial);
  const [keepDraft, preserveDraft] = useState(false);
  const [request, browse] = useState(()=>matchedPage(position));
  const [visible, display] = useState({page:latest, data:empty, revision:-1});
  const [revision, invalidate] = useState(0);
  const [loadError, fail] = useState("");
  const [loading, pending] = useState(true);
  const reader=useMemo(()=>new ConversationReader(api,{id,scope}),[api,id,scope]);
  const reload = () => {reader.invalidate();invalidate(value=>value+1);};
  useEffect(()=>observeWorkspace(changes, change=>{
    if (reader.invalidate(change)) invalidate(value=>value+1);
  }),[reader,changes]);
  useEffect(()=>{
    let active = true;
    pending(true);
    fail("");
    reader.read(thread,request.before).then(data=>{
      if (!active || !data) return;
      if (request.before && !data.messages.length) { browse(latest); return; }
      if (thread==="" && scope==="agent" && data.agentThread) {
        // The first automatic run opened Home while this editor still owns the blank draft.
        preserveDraft(true);
        select(data.agentThread);
        display({page:latest,data:empty,revision:-1});
        return;
      }
      if (thread === undefined) {
        const selected = preferredThread(data);
        select(selected);
        resolve?.(selected);
      } else {
        display({page:request,data,revision});
        if (!keepDraft) resolve?.(thread);
      }
    }).catch(reason=>{if (active) fail(String(reason));}).finally(()=>{if (active) pending(false);});
    return ()=>{active=false;};
  },[reader,thread,revision,request,keepDraft,scope]);

  function open(value:string,match?:number) {
    if (thread !== value) display({page:latest,data:empty,revision:-1});
    preserveDraft(false);
    select(value);
    browse(matchedPage(match));
    reload();
  }
  function navigate(page?:HistoryPage) {
    if (!page) return;
    browse(page);
    if (request === page) reload();
  }
  const {page,data} = visible;
  const current=!loading && !loadError && revision===visible.revision && request===page;
  const selected=data.threads.find(row=>row.id===thread);
  const receipt=current && !page.match && selected?.unreadReply===data.visibleReply?.attempt ? data.visibleReply : undefined;
  return {thread, editor:keepDraft ? "" : thread, open, data, selected, loadError, loading, current, reload, paging:{
    page, receipt, earlier:earlierPage(page,data), later:laterPage(page,data.nextBefore), navigate,
    matched:!!page.match && data.last===page.match,
  }};
}
