import { chatCommand, chatImageLimits, type ChatDestination, type ChatImages, type ChatSubmission, type ChatTarget, type Conversation, type StoredImages } from "./assistant";
import type { FollowUpMode } from "./ai-preferences";
import type { SkillDraft } from "./agents";
import type { Request } from "./request";

export type WaitingQuestion<Images=ChatImages> = {
  id:string; request:Omit<ChatSubmission,"images"> & {thread:string;expected:ChatDestination;images?:Images};
};
export type WaitingEdit = {id:string;token:string} & Pick<ChatSubmission,"prompt"|"references">;
export type ChatQueue<Images=ChatImages> = {
  items:WaitingQuestion<Images>[]; editing?:WaitingEdit; sending?:string; steerAttempt?:string;
  paused?:boolean; error?:string; skipped?:string;
};

export type ChatAddress = ChatTarget & {thread:string};
export type Outbox<Images=ChatImages> = {queue:ChatQueue<Images>; proposal?:SkillDraft; unchanged?:boolean};
export type OutboxView = Outbox<StoredImages>;
export type WaitingItemView = WaitingQuestion<StoredImages>;
export type OutboxCommand =
  | {action:"add";item:WaitingQuestion;attempt?:string;error?:string}
  | {action:"pause"|"resume"|"dismiss"|"finishProposal"}
  | {action:"promote"|"edit"|"remove"|"skip"|"retry";id:string}
  | {action:"reconfirm";id:string;accountRevision:number}
  | {action:"cancel";id:string;token:string}
  | ({action:"save"|"draft"} & WaitingEdit)
  | {action:"removeImage";id:string;group:string;index:number};
export type OutboxRequests = {
  chatOutbox: Request<ChatAddress,OutboxView>;
  outboxImage: Request<ChatAddress & {item:string;group:string;index:number},string>;
  changeOutbox: Request<ChatAddress & {command:OutboxCommand}>;
};

export function chatKey({id,scope,thread}:ChatAddress) {
  return JSON.stringify([scope ?? "meeting",id,thread]);
}

export function queueStatus(queue:ChatQueue<unknown>,data:Pick<Conversation,"failure"|"steerAttempt">) {
  const failure=data.failure?.attempt!==queue.skipped ? data.failure : undefined;
  const blocked=!!queue.items.length && !!failure && failure.status!=="cancelled";
  const paused=queue.paused || (!!queue.items.length && failure?.status==="cancelled");
  const steerAttempt=!blocked && !queue.error && !queue.editing && !queue.sending && !queue.steerAttempt ? data.steerAttempt : undefined;
  return {blocked,paused,steerAttempt,steeringAvailable:!!steerAttempt && !queue.items.some(changesContext)};
}

export function canSteer(request:Omit<ChatSubmission,"images">) {
  return !request.freshSession && !request.prompt.trimStart().startsWith("/") && !request.searchMeetings && !request.followTranscript && !request.external;
}

export function changesContext({request}:WaitingQuestion<unknown>) {
  return request.freshSession || chatCommand(request.prompt)==="compact";
}

export function followUpMode(mode:FollowUpMode, command:boolean, available:boolean):FollowUpMode {
  return available && (mode==="steer")!==command ? "steer" : "queue";
}

export function canPromote(queue:ChatQueue<unknown>,index:number) {
  if (index<0 || index>=queue.items.length || queue.sending || queue.error || queue.editing) return false;
  return !index || !queue.items.slice(0,index+1).some(changesContext);
}

export function promote(queue:ChatQueue,index:number,attempt?:string):ChatQueue {
  if (!canPromote(queue,index)) return queue;
  const items=queue.items.slice();
  const [selected]=items.splice(index,1);
  items.unshift(selected);
  return {...queue,items,paused:false,steerAttempt:canSteer(selected.request) ? attempt : undefined};
}

export function canAttach(queue:ChatQueue,question:WaitingQuestion) {
  let bytes=0;
  for (const item of [...queue.items,question]) {
    for (const image of item.request.images?.jpegs ?? []) bytes+=image.length*3/4-(image.endsWith("==") ? 2 : image.endsWith("=") ? 1 : 0);
  }
  return bytes<=chatImageLimits.totalBytes;
}

export function enqueue(queue:ChatQueue,question:WaitingQuestion,attempt?:string):ChatQueue {
  const next={...queue,items:[...queue.items,question],paused:false};
  return attempt ? promote(next,next.items.length-1,attempt) : next;
}

export function discard(queue:ChatQueue,id:string,skip=false):ChatQueue {
  const index=queue.items.findIndex(item=>item.id===id);
  if (index<0 || id===queue.sending) return queue;
  const items=queue.items.slice();
  const [removed]=items.splice(index,1);
  if (skip && removed.request.freshSession && items[index]) {
    const next=items[index];
    items[index]={...next,request:{...next.request,freshSession:true}};
  }
  if (!items.length) return {items:[]};
  return {...queue,items,editing:queue.editing?.id===id ? undefined : queue.editing,
    error:index===0 ? undefined : queue.error,steerAttempt:index===0 ? undefined : queue.steerAttempt};
}

export function editWaiting(queue:ChatQueue,id:string,change:Pick<ChatSubmission,"prompt"|"images"|"references">):ChatQueue {
  const items=queue.items.map(item=>item.id===id ? {...item,request:{...item.request,...change}} : item);
  return {...queue,items,editing:undefined};
}
