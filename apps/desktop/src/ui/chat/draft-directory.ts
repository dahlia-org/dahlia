import { isDraftAddress, type DraftMarker, type DraftText } from "../../contract/chat-draft";
import type { ChatClient, ChatLocation } from "../../contract/chat-window";
import { chatPrefix, isDraftKey, readDraftText } from "./draft-text";

type DraftStorage=Pick<Storage,"getItem"|"key"|"length">;
export type DraftRow={thread:string;preview:string;attached:boolean;temporary:boolean};
export type DraftDirectory={items:DraftRow[];current?:string;canCreate:boolean;buttonOnly?:boolean};

export function draftPreview({prompt,fresh}:DraftText) {
  if (!prompt && !fresh) return;
  return Array.from(prompt.trimStart().slice(0,160)).slice(0,80).join("").replace(/\s+/g," ").trimEnd();
}

// Unknown text must survive history cleanup, but cannot establish ownership of a Bot editor.
export function draftPresence(prefix:string,thread:string,markers:DraftMarker[]) {
  const marker=markers.find(row=>row.thread===thread);
  if (marker) return marker.attached || !!marker.temporary || !!marker.model;
  try {return draftPreview(readDraftText(localStorage,`${prefix}:${thread}`))!==undefined;}
  catch {return undefined;}
}

export function retainedDraft(api:Pick<ChatClient,"chatDraftMarkers">,workspace:string,detached:(chat:ChatLocation)=>boolean) {
  const owners=new Map<string,DraftMarker[]>();
  return async (chat:ChatLocation)=>{
    if (detached(chat)) return true;
    const {id,scope,thread}=chat;
    const prefix=chatPrefix(chat,workspace);
    let markers=owners.get(prefix);
    if (!markers) {
      markers=await api.chatDraftMarkers({id,scope});
      owners.set(prefix,markers);
    }
    return draftPresence(prefix,thread,markers) ?? true;
  };
}

export function draftFromKey(prefix:string,key:string) {
  const root=`${prefix}:`;
  if (isDraftKey(root,key)) return "";
  if (!key.startsWith(root) || !key.endsWith(":draft")) return;
  const thread=key.slice(root.length,-":draft".length);
  if (thread && isDraftAddress(thread)) return thread;
}

export function readDraftPreviews(storage:DraftStorage,prefix:string,previous?:Map<string,string>,changed?:string) {
  const previews=new Map(previous);
  function read(thread:string) {
    try {
      const preview=draftPreview(readDraftText(storage,`${prefix}:${thread}`));
      if (preview===undefined) previews.delete(thread);
      else previews.set(thread,preview);
    } catch {previews.set(thread,"");}
  }
  if (changed!==undefined) read(changed);
  else for (let index=0;index<storage.length;index++) {
    const key=storage.key(index);
    const thread=key===null ? undefined : draftFromKey(prefix,key);
    if (thread!==undefined && !previews.has(thread)) read(thread);
  }
  return previews;
}

export function draftDirectory(previews:Map<string,string>,markers:DraftMarker[],address:string|undefined,active?:Omit<DraftRow,"thread"> & {empty:boolean}):DraftDirectory {
  const current=isDraftAddress(address) ? address : undefined;
  const rows=new Map<string,DraftRow>();
  for (const [thread,preview] of previews) rows.set(thread,{thread,preview,attached:false,temporary:false});
  for (const {thread,attached,temporary,model} of markers) {
    if (!attached && !model && temporary===false) rows.delete(thread);
    else rows.set(thread,{thread,preview:temporary===undefined ? previews.get(thread) ?? "" : "",attached,temporary:!!temporary});
  }
  if (current!==undefined && active) {
    const {empty,...row}=active;
    if (empty && !markers.some(marker=>marker.thread===current && marker.model)) rows.delete(current);
    else rows.set(current,{thread:current,...row});
  }
  return {items:[...rows.values()],current,canCreate:address!==undefined && (current===undefined || rows.has(current))};
}
