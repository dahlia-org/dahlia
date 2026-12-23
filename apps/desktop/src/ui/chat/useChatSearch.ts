import { useEffect, useState } from "react";
import type { ChatClient } from "../../contract/chat-window";
import type { ChatHit, ChatSearch } from "../../contract/assistant";
import { observeWorkspace } from "../workspace-changes";

type Results = {key:string; items:ChatHit[]; more:boolean; pending:boolean; error?:string};

export function useChatSearch(api:ChatClient,filter:ChatSearch,changes?:EventTarget) {
  const {surface,target,project,projects,from,until}=filter;
  const query=filter.query.trim();
  const enabled=!!query || surface==="references";
  const id=target?.id,scope=target?.scope;
  const key=JSON.stringify([query,surface,id,scope,project,projects,from,until]);
  const [result,display]=useState<Results>();
  const [page,request]=useState<{key:string;offset:number}>();
  const [revision,reload]=useState(0);
  const offset=page?.key===key ? page.offset : 0;
  useEffect(()=>request(undefined),[key]);
  useEffect(()=>{
    if (!enabled || !changes) return;
    return observeWorkspace(changes,change=>{
      if (["meeting","meetings","projects","agents","conversation","tasks"].includes(change.kind)) {
        request(undefined);
        reload(value=>value+1);
      }
    });
  },[changes,enabled]);
  useEffect(()=>{
    if (!enabled) { display(undefined);return; }
    let active=true;
    const empty={key,items:[],more:false,pending:true};
    display(previous=>previous?.key===key ? {...previous,pending:true,error:undefined} : empty);
    const timer=setTimeout(()=>{
      api.searchChats({surface,query,offset,project,projects,from,until,target:id===undefined ? undefined : {scope,id}}).then(page=>{
        if (active) display(previous=>{
          const first=previous?.key===key ? previous.items.slice(0,offset) : [];
          const seen=new Set(first.map(item=>item.thread));
          return {key,items:first.concat(page.items.filter(item=>!seen.has(item.thread))),more:page.more,pending:false};
        });
      },reason=>{ if (active) display({...empty,pending:false,error:String(reason)}); });
    },offset || !query ? 0 : 150);
    return ()=>{active=false;clearTimeout(timer);};
  },[api,key,query,enabled,surface,id,scope,project,projects,from,until,offset,revision]);
  const current=result?.key===key ? result : undefined;
  const items=current?.items ?? [];
  return {items,pending:enabled && (!current || current.pending),error:current?.error,more:current?.more,
    next:()=>request({key,offset:items.length})};
}
