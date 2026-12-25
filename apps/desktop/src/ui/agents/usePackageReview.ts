import { useState } from "react";
import type { AgentPackageReview } from "../../contract/agent-packages";
import type { Client } from "../../contract/api";
import { language, requestError } from "../language";

export function usePackageReview(api:Client,fail:(error:string)=>void,agent?:string) {
  const [review,setReview]=useState<AgentPackageReview>();
  const [loading,setLoading]=useState(false);
  async function prepare(url?:string) {
    fail("");
    setLoading(true);
    try { setReview(await api.reviewAgentPackage({language:language(),agent,url}) ?? undefined); }
    catch (reason) { fail(requestError(reason)); }
    finally { setLoading(false); }
  }
  function discard() {
    if (!review) return;
    setReview(undefined);
    void api.discardAgentPackage({token:review.token}).catch(reason=>fail(requestError(reason)));
  }
  return {review,loading,prepare,discard};
}
