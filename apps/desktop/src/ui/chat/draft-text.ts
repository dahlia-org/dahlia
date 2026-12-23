import type { ChatTarget } from "../../contract/assistant";
import type { DraftText } from "../../contract/chat-draft";

type DraftStorage=Pick<Storage,"getItem"|"setItem"|"removeItem">;

export function chatPrefix({scope,id}:ChatTarget,workspace?:string) {
  return `chat:${scope ?? "meeting"}:${id || workspace}`;
}

export function isDraftKey(key:string,changed:string|null) {
  return changed===null || changed===`${key}:draft` || changed===key || changed===`${key}:fresh`;
}

export function readDraftText(storage:Pick<Storage,"getItem">,key:string):DraftText {
  const value=storage.getItem(`${key}:draft`);
  if (value===null) return {prompt:storage.getItem(key) ?? "",fresh:storage.getItem(`${key}:fresh`)==="true"};
  const draft=JSON.parse(value);
  if (typeof draft?.prompt!=="string" || typeof draft.fresh!=="boolean") throw new Error("Invalid chat draft");
  return {prompt:draft.prompt,fresh:draft.fresh};
}

export function writeDraftText(storage:DraftStorage,key:string,text:DraftText) {
  const keep=text.prompt || text.fresh;
  if (keep) storage.setItem(`${key}:draft`,JSON.stringify(text));
  storage.removeItem(key);
  storage.removeItem(`${key}:fresh`);
  if (!keep) storage.removeItem(`${key}:draft`);
}
