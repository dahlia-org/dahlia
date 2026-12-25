import { useState } from "react";
import type { Client } from "../../contract/api";
import { NewAgentDialog } from "./NewAgentDialog";
import { AgentGallery } from "./AgentGallery";
import { newAgentDraft, type AgentDraft } from "./agent-draft";
import { PackageReview } from "./PackageReview";
import { usePackageReview } from "./usePackageReview";

type Props = {api:Client; changes:EventTarget; start:"blank"|"templates"; close:()=>void; saved:(id:string)=>void};

export function AgentCreation({api,changes,start,close,saved}:Props) {
  const [blank]=useState(()=>start==="blank" ? newAgentDraft() : undefined);
  const [gallery,browse]=useState(!blank);
  const [draft,select]=useState<AgentDraft>();
  const [error,fail]=useState("");
  const {review,prepare,discard,loading,canDismiss}=usePackageReview(api,fail);
  function dismiss() {
    discard();
    if (!blank) return close();
    fail("");
    browse(false);
  }
  return <>
    {blank && <NewAgentDialog api={api} changes={changes} draft={blank} browse={()=>browse(true)} close={close} saved={saved}/>}
    {gallery && <AgentGallery close={canDismiss ? dismiss : undefined} loading={loading} error={error} prepare={prepare}
      choose={template=>select(newAgentDraft(template))}/>}
    {draft && <NewAgentDialog api={api} changes={changes} draft={draft} close={()=>select(undefined)} saved={saved}/>}
    {review && <PackageReview api={api} review={review} exporting={false} close={discard} saved={saved}/>}
  </>;
}
