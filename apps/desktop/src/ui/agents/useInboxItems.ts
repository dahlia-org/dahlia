import { useEffect, useRef, useState } from "react";
import type { Client } from "../../contract/api";
import type { InboxItem, ItemQuery } from "../../contract/inbox-items";
import { observeWorkspace } from "../workspace-changes";

type Feed = {items:InboxItem[]; next?:string};

export function useInboxItems(api:Client,changes:EventTarget,{agent,resolved}:Omit<ItemQuery,"before">) {
  const [page,setPage]=useState<Feed>();
  const [error,fail]=useState("");
  const [loading,setLoading]=useState(true);
  const [pages,expand]=useState(1);
  const [revision,refresh]=useState(0);
  const loaded=useRef<{revision:number; pages:number; page:Feed} | null>(null);
  const retry=()=>refresh(current=>current+1);
  useEffect(()=>observeWorkspace(changes,change=>{
    if (change.kind==="tasks" && (!agent || !change.agent || change.agent===agent)) retry();
    if (change.kind==="agents" && (!agent || !change.id || change.id===agent)) retry();
  }),[agent,changes]);
  useEffect(()=>{
    let cancelled=false;
    async function load() {
      setLoading(true);
      fail("");
      const previous=loaded.current?.revision===revision ? loaded.current : null;
      const feed:Feed=previous ? {items:[...previous.page.items],next:previous.page.next} : {items:[]};
      try {
        for (let index=previous?.pages ?? 0;index<pages;index++) {
          const chunk=await api.inboxItems({agent,resolved,before:feed.next});
          if (cancelled) return;
          feed.items.push(...chunk.items);
          feed.next=chunk.next;
          if (!feed.next) break;
        }
        loaded.current={revision,pages,page:feed};
        setPage(feed);
      } catch (reason) {
        if (!cancelled) fail(String(reason));
      } finally {
        if (!cancelled) setLoading(false);
      }
    }
    void load();
    return ()=>{cancelled=true;};
  },[api,agent,resolved,pages,revision]);
  return {page,error,loading,retry,more:()=>expand(current=>current+1)};
}
