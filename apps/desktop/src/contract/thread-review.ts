import type { ModelChoice } from "./provider";
import type { ThreadOrigin, ThreadRun } from "./thread-runs";

export const threadStates=["idle","queued","running","waitingForUser","interrupted","failed"] as const;
export type ThreadState=typeof threadStates[number];
export type ThreadSummary={
  id:string; title:string; source:"personal"|"meeting"|"agent"|"helper"; owner?:string;
  updated:number; status:ThreadState;
};
export type ThreadMessage={
  position:number; created:number; role:"user"|"assistant"; body:string;
  threadOrigin?:ThreadOrigin; run?:string;
  agentTurn?:"greeting"|"notice"; freshSession?:true; steer?:true; truncated?:true; offset?:number;
};
export type ThreadReviewRoute={parent:string;destination:string;model:ModelChoice;recipient?:ModelChoice};
export type ThreadReview={kind:"threads";route?:ThreadReviewRoute} & (
  | {action:"list"|"search"; query?:string; statuses?:ThreadState[]; helpers?:boolean; items:ThreadSummary[]; more:boolean}
  | {action:"read"; item:ThreadSummary; messages:ThreadMessage[]; more:boolean}
  | {action:"rename"; item:ThreadSummary; title:string}
  | {action:"create"; title:string}
  | {action:"launch"; title:string; prompt:string; model:ModelChoice}
  | {action:"send"; item:ThreadSummary; prompt:string; model:ModelChoice; recipient?:ModelChoice; steer:boolean}
  | {action:"wait"; item:ThreadSummary; run:ThreadRun; timeout:number}
  | {action:"interrupt"; item:ThreadSummary; runs:{id:string;prompt:string}[]}
);
