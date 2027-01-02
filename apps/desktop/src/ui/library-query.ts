import { createEffect, createSignal, onCleanup } from "solid-js";
import { requestError } from "./language-core";
import { createLatestRequest } from "./latest-request";
import { observeWorkspace } from "./workspace-changes";

export function createLibraryQuery<T>(changes:EventTarget,load:()=>Promise<T>) {
  const [data,show]=createSignal<T>();
  const [error,fail]=createSignal("");
  const [revision,update]=createSignal(0);
  const refresh=()=>update(n=>n+1);
  const request=createLatestRequest();
  onCleanup(observeWorkspace(changes,({kind})=>{
    if (kind==="meeting" || kind==="meetings" || kind==="projects" || kind==="recordings") refresh();
  }));
  onCleanup(()=>request.cancel());
  createEffect(revision,()=>{
    fail("");
    void request.run(load,value=>show(()=>value),reason=>fail(requestError(reason)));
  });
  return {data,error,refresh};
}
