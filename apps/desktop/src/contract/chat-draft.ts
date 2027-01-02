import type { ChatTarget, ReferencePreview, ReferenceSource } from "./assistant";
import type { ChatAddress } from "./chat-queue";
import type { ModelChoice } from "./provider";
import type { Request } from "./request";

export type Attachment={source:ReferenceSource;preview:ReferencePreview};
export type DraftText={prompt:string;fresh:boolean};
export type DraftRecovery=DraftText & {protectOriginal?:true};
export type DraftMarker={thread:string;attached:boolean;temporary?:boolean;model?:boolean};

export function isDraftAddress(thread?:string) {
  return thread==="" || typeof thread==="string" && /^draft:[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/.test(thread);
}

export function newDraftAddress() {return `draft:${crypto.randomUUID()}`;}

export function storedAddress<Address extends ChatAddress>(address:Address) {
  return isDraftAddress(address.thread) ? {...address,thread:""} : address;
}
export type ChatDraft={images:string[];references:Attachment[];choice?:ModelChoice|null;preparing?:string;error?:"size"|"read";recovery?:DraftRecovery};
export type DraftChange=
  | {action:"recovery";text:DraftRecovery|null}
  | {action:"references";references:Attachment[]}
  | {action:"model";choice:ModelChoice|null}
  | {action:"prepare";batch:string;count:number}
  | {action:"append";batch:string;data:string}
  | {action:"cancel";batch:string}
  | {action:"remove";index:number}
  | {action:"clear"|"dismiss"};

export type ChatDraftRequests={
  chatDraftMarkers: Request<ChatTarget,DraftMarker[]>;
  chatDraft: Request<ChatAddress,ChatDraft>;
  changeChatDraft: Request<ChatAddress & {change:DraftChange}>;
};

export function hasMaterials(draft?:ChatDraft) {
  return !!(draft?.images.length || draft?.references.length || draft?.preparing);
}
