import { createEffect, createSignal } from "solid-js";
import type { WorkspaceChange } from "../contract/workspace";
import { createRequestError } from "./language-core";
import { observeWorkspace } from "./workspace-changes";

export function createWorkspaceQuery<T>(changes:EventTarget,read:(current:()=>boolean)=>Promise<T>,matches:(change:WorkspaceChange)=>boolean) {
  const [data,setData]=createSignal<T>();
  const [error,fail]=createRequestError();
  const [loading,setLoading]=createSignal(false);
  let version=0;
  let subscribers=0,queued=false,stop:()=>void;
  function refresh() {
    if (queued) return;
    queued=true;
    version++;
    queueMicrotask(async()=>{
      queued=false;
      if (!subscribers) return;
      const ticket=version;
      const current=()=>ticket===version;
      setLoading(true);
      try {
        const result=await read(current);
        if (current()) {setData(()=>result);fail("");}
      } catch (reason) {
        if (current()) fail(reason);
      } finally {if (current()) setLoading(false);}
    });
  }
  function watch(enabled:()=>boolean|string=()=>true) {
    createEffect(enabled,active=>{
      if (!active) return;
      if (++subscribers===1) {
        stop=observeWorkspace(changes,event=>{if (matches(event)) refresh();});
        refresh();
      }
      return ()=>{if (!--subscribers) {stop();version++;}};
    });
  }
  return {data,error,loading,refresh,watch};
}
