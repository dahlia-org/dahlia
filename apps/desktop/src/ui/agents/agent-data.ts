import { useCallback, useEffect, useState } from "react";
import type { Client } from "../../contract/api";
import type { InboxQuery } from "../../contract/tasks";
import type { EventQuery } from "../../contract/agent-events";
import { latestRequest, observeWorkspace } from "../workspace-changes";

export function useInbox(api: Client, changes: EventTarget, {agent,filter,before,task}:InboxQuery) {
  const fetchPage=useCallback(()=>api.inbox({agent,filter,before,task}),[api,agent,filter,before,task]);
  return useTaskPage(fetchPage,changes,agent);
}

export function useAgentEvents(api:Client,changes:EventTarget,{agent,filter,before}:EventQuery) {
  const fetchPage=useCallback(()=>api.agentEvents({agent,filter,before}),[api,agent,filter,before]);
  const result=useTaskPage(fetchPage,changes,agent);
  const deadline=Math.min(...(result.page?.events ?? []).map(event=>event.transcriptDeadline ?? Infinity));
  useEffect(()=>{
    if (!Number.isFinite(deadline)) return;
    const timer=setTimeout(result.retry,Math.max(0,deadline-Date.now())+50);
    return ()=>clearTimeout(timer);
  },[deadline,result.retry]);
  return result;
}

export function useTaskPage<Page>(fetchPage:()=>Promise<Page>,changes:EventTarget,agent?:string) {
  const [page, setPage] = useState<Page>();
  const [error, setError] = useState("");
  const [revision, refresh] = useState(0);
  useEffect(() => {
    const request = latestRequest();
    const load = () => request.run(fetchPage, data => {
      setPage(data);
      setError("");
    }, reason => setError(String(reason)));
    const unsubscribe = observeWorkspace(changes, change => {
      if (change.kind==="agents" && (!agent || change.id===agent)) void load();
      if (change.kind === "tasks" && (!agent || !change.agent || change.agent === agent)) void load();
      if (change.kind === "recordings" || change.kind === "recordingStatus" || change.kind === "preferences") void load();
    });
    void load();
    return () => { unsubscribe(); request.cancel(); };
  }, [fetchPage, changes, agent, revision]);
  const retry=useCallback(()=>refresh(value=>value+1),[]);
  return {page, error, retry};
}
