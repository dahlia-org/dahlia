import { createEffect, createSignal } from "solid-js";
import type { Client } from "../../contract/api";
import type { WorkspaceChange } from "../../contract/workspace";
import { createRequestError } from "../language";
import { observeWorkspace } from "../workspace-changes";

// The dashboard and sidebar can share one count read. Stop when the last surface closes.
export function inboxQuery<T>(changes:EventTarget,read:(current:()=>boolean)=>Promise<T>,matches:(change:WorkspaceChange)=>boolean) {
  const [data,show]=createSignal<T>();
  const [error,fail]=createRequestError();
  const [loading,busy]=createSignal(false);
  let version=0;
  let users=0,queued=false,stop:()=>void;
  function refresh() {
    if (queued) return;
    queued=true;
    version++;
    queueMicrotask(async()=>{
      queued=false;
      if (!users) return;
      const ticket=version;
      const current=()=>ticket===version;
      busy(true);
      try {
        const result=await read(current);
        if (current()) {show(()=>result);fail("");}
      } catch (reason) {
        if (current()) fail(reason);
      } finally {if (current()) busy(false);}
    });
  }
  function watch(enabled:()=>boolean|string=()=>true) {
    createEffect(enabled,active=>{
      if (!active) return;
      if (++users===1) {
        stop=observeWorkspace(changes,event=>{if (matches(event)) refresh();});
        refresh();
      }
      return ()=>{if (!--users) {stop();version++;}};
    });
  }
  return {data,error,loading,refresh,watch};
}

export function createDirectory(api:Pick<Client,"agentRoster"|"inboxCounts">,changes:EventTarget) {
  return {
    roster:inboxQuery(changes,()=>api.agentRoster({}),event=>event.kind==="agents"),
    counts:inboxQuery(changes,()=>api.inboxCounts({}),event=>event.kind==="agents" || event.kind==="tasks"),
  };
}
export type Directory=ReturnType<typeof createDirectory>;

export function botQuery<T>(changes:EventTarget,id:string,read:()=>Promise<T>) {
  const query=inboxQuery(changes,read,event=>event.kind==="tasks" && (!event.agent || event.agent===id) ||
    event.kind==="agents" && (!event.id || event.id===id) || event.kind==="preferences");
  query.watch();
  return query;
}
