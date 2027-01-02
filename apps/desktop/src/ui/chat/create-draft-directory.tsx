import { createEffect, createMemo, createSignal } from "solid-js";
import type { ChatTarget } from "../../contract/assistant";
import { isDraftAddress, type DraftText } from "../../contract/chat-draft";
import type { ChatClient } from "../../contract/chat-window";
import { createWorkspaceQuery } from "../workspace-query";
import { draftDirectory, draftFromKey, draftPreview, readDraftPreviews } from "./draft-directory";

export type DraftEditor=DraftText & {attached:boolean;temporary:boolean};

export function createDraftDirectory(api:Pick<ChatClient,"chatDraftMarkers">,changes:EventTarget,target:ChatTarget,prefix:string,address?:string) {
  const [previews,display]=createSignal(new Map<string,string>());
  const [editor,edit]=createSignal<DraftEditor>();
  const markers=createWorkspaceQuery(changes,()=>api.chatDraftMarkers(target),event=>event.kind==="chatDraft" &&
    isDraftAddress(event.thread) && event.target.id===target.id && event.target.scope===target.scope);
  markers.watch(()=>target.scope!=="agent");
  createEffect(()=>target.scope!=="agent",enabled=>{
    if (!enabled) return;
    function stored(event?:StorageEvent) {
      const key=event?.key;
      const thread=key==null ? undefined : draftFromKey(prefix,key);
      if (key!=null && thread===undefined) return;
      display(previous=>{
        try {return readDraftPreviews(localStorage,prefix,thread===undefined ? undefined : previous,thread);}
        catch {return previous;}
      });
    }
    stored();
    window.addEventListener("storage",stored);
    return ()=>window.removeEventListener("storage",stored);
  });
  const directory=createMemo(()=>{
    const active=editor();
    const preview=active && draftPreview(active);
    return draftDirectory(previews(),markers.data() ?? [],address,active && {
      preview:preview ?? "",empty:preview===undefined && !active.attached,attached:active.attached,temporary:active.temporary,
    });
  });
  return {edit,items:()=>directory().items,canCreate:()=>directory().canCreate,error:markers.error,refresh:markers.refresh};
}
