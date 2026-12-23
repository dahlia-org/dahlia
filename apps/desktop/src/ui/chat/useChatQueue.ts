import { useEffect, useState } from "react";
import type { ChatClient } from "../../contract/chat-window";
import type { ChatTarget, Conversation } from "../../contract/assistant";
import { chatKey, queueStatus, type OutboxView, type OutboxCommand, type WaitingQuestion } from "../../contract/chat-queue";
import { latestRequest, observeWorkspace } from "../workspace-changes";

type Options = ChatTarget & {
  api:ChatClient; changes:EventTarget; thread?:string; data:Conversation; fail:(reason:string)=>void;
};

const empty:OutboxView={queue:{items:[]}};

export function useChatQueue({api,id,scope,thread,changes,data,fail}:Options) {
  const [snapshot,show]=useState<{key:string;state:OutboxView}>();
  const address={id,scope,thread:thread ?? ""};
  const key=chatKey(address);
  const current=snapshot?.key===key ? snapshot.state : undefined;
  const {queue,proposal,unchanged}=current ?? empty;
  const status=queueStatus(queue,data);

  useEffect(()=>{
    if (!thread) {show(undefined);return;}
    const request=latestRequest();
    const read=()=>request.run(()=>api.chatOutbox(address),state=>show({key,state}),reason=>fail(String(reason)));
    const stop=observeWorkspace(changes,change=>{
      if (change.kind==="outbox" && change.thread===thread && change.target.id===id && change.target.scope===scope) void read();
    });
    void read();
    return ()=>{request.cancel();stop();};
  },[api,key,changes]);

  async function change(command:OutboxCommand) {
    if (!thread) return false;
    try { await api.changeOutbox({...address,command}); return true; }
    catch (reason) { fail(String(reason)); return false; }
  }
  function add(item:WaitingQuestion,steer:boolean,error?:string) {
    return change({action:"add",item,attempt:steer && status.steeringAvailable ? status.steerAttempt : undefined,error});
  }
  const pause=()=>change({action:"pause"});
  const resume=()=>change({action:"resume"});
  const dismiss=()=>{if (unchanged) void change({action:"dismiss"});};
  const loadImage=(item:string,group:string,index:number)=>api.outboxImage({...address,item,group,index});
  return {queue,change,add,pause,resume,...status,accountRevision:data.accountRevision,loadImage,previewReference:api.previewReference,
    proposal,unchanged,dismiss,loading:!!thread && !current};
}
