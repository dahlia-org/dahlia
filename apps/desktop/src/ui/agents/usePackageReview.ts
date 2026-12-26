import { useCallback, useEffect, useRef, useState } from "react";
import type { AgentPackageReview } from "../../contract/agent-packages";
import type { Client } from "../../contract/api";
import { language, requestError } from "../language";

export function usePackageReview(api:Client,fail:(error:string)=>void,agent?:string) {
  const [review,setReview]=useState<AgentPackageReview>();
  const [loading,setLoading]=useState<"url"|"local">();
  const pending=useRef<string | symbol | undefined>(undefined);
  const cancel=useCallback(()=>{
    const requestId=pending.current;
    pending.current=undefined;
    if (typeof requestId==="string") void api.discardAgentPackage({requestId}).catch(()=>{});
  },[api]);
  useEffect(()=>cancel,[cancel]);
  async function prepare(url?:string) {
    if (pending.current) return;
    const request=url===undefined ? Symbol() : crypto.randomUUID();
    pending.current=request;
    fail("");
    setLoading(url===undefined ? "local" : "url");
    try {
      const result=await api.reviewAgentPackage({language:language(),agent,url,requestId:typeof request==="string" ? request : undefined});
      if (pending.current===request) setReview(result ?? undefined);
      else if (result) await api.discardAgentPackage({token:result.token});
    } catch (reason) {
      if (pending.current===request) fail(requestError(reason));
    } finally {
      if (pending.current===request) {
        pending.current=undefined;
        setLoading(undefined);
      }
    }
  }
  function discard() {
    cancel();
    setLoading(undefined);
    if (!review) return;
    setReview(undefined);
    void api.discardAgentPackage({token:review.token}).catch(reason=>fail(requestError(reason)));
  }
  return {review,loading:!!loading,canDismiss:loading!=="local",prepare,discard};
}
