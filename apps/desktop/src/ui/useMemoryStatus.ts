import { useEffect, useState } from "react";
import type { AssistantRequests, MemoryStatus } from "../contract/assistant";
import type { RequestClient } from "../contract/request";
import { requestError } from "./language";
import { latestRequest, observeWorkspace } from "./workspace-changes";

export type MemorySource = {api:RequestClient<Pick<AssistantRequests,"memoryStatus">>; changes:EventTarget};

export function useMemoryStatus({api,changes}:MemorySource) {
  const [status,receive]=useState<MemoryStatus>();
  const [error,fail]=useState("");
  const [version,refresh]=useState(0);
  useEffect(()=>{
    const request=latestRequest();
    const load=()=>request.run(()=>api.memoryStatus({}),state=>{
      receive(state);
      fail("");
    },reason=>{
      receive(undefined);
      fail(requestError(reason));
    });
    void load();
    const stop=observeWorkspace(changes,change=>{
      if (change.kind==="preferences" || change.kind==="agents") void load();
    });
    return ()=>{request.cancel();stop();};
  },[api,changes,version]);
  return {status,error,retry:()=>refresh(value=>value+1)};
}
