import type { Request } from "./request";
import type { RelatedTask, TaskNotice, WorkerSummary } from "./tasks";

export const itemLimits = {title:140, body:4000, options:5, option:300} as const;
export type ItemDraft = {
  kind:TaskNotice; title:string; body:string; options:string[]; recommended:number|null;
};
export type InboxItem = ItemDraft & {
  id:string; agent:string; created:number; revision:number; task:string|null; thread:string|null;
  status:"open"|"done"|"dismissed"; answer:string|null;
};
export type ItemQuery = {agent?:string; before?:string; resolved:boolean};
export type ItemDecision = Pick<InboxItem,"agent"|"id"|"revision"> & (
  | {action:"answer"; answer:string}
  | {action:"dismiss"|"accept"|"acknowledge"}
);
export type ItemRequests = {
  inboxItems:Request<ItemQuery,{items:InboxItem[]; next?:string}>;
  decideItem:Request<ItemDecision>;
};

export type RecordingSignal = {
  id:string; at:number; note:string; kind:"meeting.started"|"meeting.ended"; instructions:string;
  meeting:string; recording:string; started:number; from:number; to:number|null; transcriptTimeout?:boolean;
};
export type InboxSignal = RecordingSignal | {id:string; at:number; note:string} & (
  | {kind:"reminder"}
  | {kind:"reply"; item:string; itemKind:"question"|"suggestion"; task:string|null; thread:string|null; answer:string|null}
  | {kind:"incoming"; task:string; thread:string; topic:string|null; reference:string|null; service?:string; key?:string}
);
export type TaskSignal = Exclude<InboxSignal,{kind:"reminder"}>;
export function recordingData(event:RecordingSignal) {
  return {meeting_id:event.meeting,recording_id:event.recording,started_at:new Date(event.started).toISOString(),
    from_elapsed_seconds:event.from,...event.to!==null && {to_elapsed_seconds:event.to},instructions:event.instructions,
    ...event.transcriptTimeout && {transcript_timeout:true}};
}
export type PendingItem = Pick<InboxItem,"id"|"kind"|"title"|"created"|"task"|"thread">;
export type AgentInboxPage = {
  events:InboxSignal[]; tasks:WorkerSummary[]; items:PendingItem[]; next:number|null;
  related?:Record<string,RelatedTask[]>;
};
export type InboxReview =
  | {kind:"inbox"; action:"create"; draft:ItemDraft; related?:WorkerSummary; meeting?:RecordingSignal[]}
  | {kind:"inbox"; action:"read"; page:AgentInboxPage}
  | {kind:"inbox"; action:"close"; events:InboxSignal[]};
