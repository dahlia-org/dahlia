import { useEffect, useState } from "react";
import type { Client } from "../../contract/api";
import type { ChatDraft, DraftChange } from "../../contract/chat-draft";
import { chatKey, type ChatAddress } from "../../contract/chat-queue";
import { latestRequest, observeWorkspace } from "../workspace-changes";

const empty:ChatDraft={images:[],references:[]};

export function useChatDraft(api:Pick<Client,"chatDraft"|"changeChatDraft">,changes:EventTarget,address:ChatAddress,fail:(error:string)=>void,inactive=false) {
  const key=chatKey(address);
  const [snapshot,show]=useState<{key:string;value:ChatDraft}>();
  const current=snapshot?.key===key ? snapshot.value : undefined;
  useEffect(()=>{
    if (inactive) {show(undefined);return;}
    const request=latestRequest();
    const read=()=>request.run(()=>api.chatDraft(address),value=>show({key,value}),reason=>fail(String(reason)));
    const stop=observeWorkspace(changes,event=>{
      if (event.kind==="chatDraft" && chatKey({...event.target,thread:event.thread})===key) void read();
    });
    void read();
    return ()=>{request.cancel();stop();};
  },[api,changes,key,inactive]);

  async function change(change:DraftChange) {
    try { await api.changeChatDraft({...address,change});return true; }
    catch (reason) { fail(String(reason));return false; }
  }
  return {value:current ?? empty,loading:!current,change};
}

export type DraftController=ReturnType<typeof useChatDraft>;
