import type { ChatHit, ReferenceSource } from "../../contract/assistant";
import type { Attachment } from "../../contract/chat-draft";
import { translate } from "../language-core";

export function referenceLabel(kind:ReferenceSource["kind"]) {
  return kind==="thread" ? translate("チャット") : kind==="summary" ? translate("要約") : translate("文字起こし");
}

export function availableChats(hits:ChatHit[],thread:string|undefined,items:Attachment[]) {
  const hidden=new Set(items.filter(item=>item.source.kind==="thread").map(item=>item.source.id));
  return hits.filter(hit=>hit.thread!==thread && !hidden.has(hit.thread));
}

export function navigateReferences(dialog:HTMLDialogElement,event:KeyboardEvent) {
  if (event.isComposing || event.keyCode===229) return;
  const controls=Array.from(dialog.querySelectorAll<HTMLElement>("input,.reference-results button:not([disabled])"));
  const index=controls.indexOf(event.target as HTMLElement);
  if (index<0) return;
  if (index===0 && event.key==="Enter") {event.preventDefault();controls[1]?.click();}
  if (event.key==="ArrowUp" || event.key==="ArrowDown") {
    event.preventDefault();controls[index+(event.key==="ArrowDown" ? 1 : -1)]?.focus();
  }
}
