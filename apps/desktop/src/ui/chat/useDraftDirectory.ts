import { useEffect, useMemo, useState } from "react";
import type { ChatTarget } from "../../contract/assistant";
import { isDraftAddress, type DraftMarker, type DraftText } from "../../contract/chat-draft";
import type { ChatClient } from "../../contract/chat-window";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { draftDirectory, draftFromKey, draftPreview, readDraftPreviews } from "./draft-directory";

type Options=ChatTarget & {
  api:Pick<ChatClient,"chatDraftMarkers">; changes:EventTarget; prefix:string; address?:string;
  editor?:DraftText & {attached:boolean;temporary:boolean}; fail:(reason:string)=>void;
};

export function useDraftDirectory({api,changes,id,scope,prefix,address,editor,fail}:Options) {
  const [previews,display]=useState(new Map<string,string>());
  const [markers,mark]=useState<DraftMarker[]>([]);
  useEffect(()=>{
    function stored(event:StorageEvent) {
      const thread=event.key===null ? undefined : draftFromKey(prefix,event.key);
      if (event.key!==null && thread===undefined) return;
      display(previous=>{
        try {return readDraftPreviews(localStorage,prefix,thread===undefined ? undefined : previous,thread);}
        catch {return previous;}
      });
    }
    try {display(readDraftPreviews(localStorage,prefix));} catch {display(new Map());}
    window.addEventListener("storage",stored);
    return ()=>window.removeEventListener("storage",stored);
  },[prefix,address]);
  useEffect(()=>{
    const request=latestRequest();
    const load=()=>request.run(()=>api.chatDraftMarkers({id,scope}),mark,reason=>fail(String(reason)));
    const stop=observeWorkspace(changes,event=>{
      if (event.kind==="chatDraft" && isDraftAddress(event.thread) && event.target.id===id && event.target.scope===scope) void load();
    });
    void load();
    return ()=>{request.cancel();stop();};
  },[api,changes,id,scope,fail]);
  const preview=editor && isDraftAddress(address) ? draftPreview(editor) : undefined;
  const attached=editor?.attached,temporary=editor?.temporary;
  return useMemo(()=>{
    const directory=draftDirectory(previews,markers,address,attached===undefined ? undefined : {
      preview:preview ?? "",empty:preview===undefined && !attached,attached,temporary:!!temporary,
    });
    return scope==="agent" ? {...directory,canCreate:false} : directory;
  },[scope,previews,markers,address,preview,attached,temporary]);
}
