import type { ServiceSelection } from "./gateway";
import type { FileReview } from "./chat-files";
import type { WebReview } from "./web-access";
import type { CalendarEditReview, CalendarReview } from "./calendar-review";
import type { ModelChoice } from "./provider";
import type { SettingsReview } from "./setting-navigation";
import type { ThreadReview } from "./thread-review";
import type { DelegationReview, HelperSummary } from "./delegations";
import type { InboxReview, TaskSignal } from "./inbox-items";
import type { QueuedRequest, Reminder, ReminderDraft, Schedule, ScheduleDraft, TaskResolution, WorkerSummary } from "./tasks";

export type ExternalReview = ServiceSelection & {kind:"external"; name:string; arguments:string} &
  ({owner:"Pi"} | {owner:"Dahlia";serverId:string});
export type McpPageReview = ServiceSelection & {kind:"mcpPage"; action:"open"|"finished"; url:string; message:string};
export const approvalModes=["ask","autoReview","fullAccess"] as const;
export type ApprovalMode=typeof approvalModes[number];
export type ApprovalChange={previous:ApprovalMode; mode:ApprovalMode};

export function limitedApproval(requested:ApprovalMode,limit:ApprovalMode) {
  const rank=Math.min(approvalModes.indexOf(requested),approvalModes.indexOf(limit));
  return approvalModes[rank] ?? "ask";
}

export type ReviewFallback="unavailable"|"tooLarge"|"unconfigured";
export type ScheduleReview =
  | {kind:"schedules"; schedules:Schedule[]}
  | {kind:"schedule"; action:"create"|"update"|"pause"|"resume"|"delete"; previous?:Schedule; draft:ScheduleDraft; automatic?:ModelChoice};
export type DocumentReview =
  | {kind:"checklist"; action:"read"; body:string}
  | {kind:"checklist"|"soul"; action:"edit"; before:string; after:string};
export type WorkerReview =
  | {kind:"workers"; action:"list"; items:(WorkerSummary|HelperSummary)[]; helpers:boolean; more:boolean}
  | {kind:"workers"; action:"search"; query:string; items:WorkerSummary[]; more:boolean}
  | {kind:"workers"; action:"rename"; item:WorkerSummary; before:string; after:string}
  | {kind:"workers"; action:"finish"; item:WorkerSummary; resolution:TaskResolution}
  | {kind:"workers"; action:"read"; item:WorkerSummary; prompt:string; result:string; more:boolean}
  | {kind:"workers"; action:"wait"; item:WorkerSummary; timeout:number}
  | {kind:"workers"; action:"receipt"; message:string}
  | {kind:"workers"; action:"launch"; message:string; destination:ModelChoice; suggested:boolean; events?:TaskSignal[]}
  | {kind:"workers"; action:"send"; item:WorkerSummary; message:string; destination:ModelChoice; events?:TaskSignal[]; delivery?:"queue"|"steer"}
  | {kind:"workers"; action:"interrupt"; item:WorkerSummary; prompt?:string; queued:QueuedRequest[]};
export function sharesWorkerData(review:WorkerReview) {
  return review.action==="read" || review.action==="list" || review.action==="search" || review.action==="wait" || review.action==="receipt";
}
export type ReminderReview =
  | {kind:"reminders"; action:"create"; items:[ReminderDraft]}
  | {kind:"reminders"; action:"cancel"; items:Reminder[]};
export type AgentReview = {agent:string; paused:boolean} & (ScheduleReview | DocumentReview | WorkerReview | ReminderReview | InboxReview);
export type ProjectReview = {kind:"project"} & (
  | {action:"create"|"update"; before?:{name:string;instructions:string}; after:{name:string;instructions:string}}
  | {action:"assign"; meeting:string; created:number; before:string|null; after:string|null}
);
export type ToolProposal = ExternalReview | McpPageReview | AgentReview | SettingsReview | CalendarReview | CalendarEditReview | DelegationReview | ThreadReview | ProjectReview | FileReview | WebReview;
export type ToolReview = {id:string; remainingReviews?:number; fallback?:ReviewFallback} & (ToolProposal | {kind:"workerWait"; item:{title:string}; deadline:number});

export function escapeDirection(unit:string) {
  return `\\u${unit.charCodeAt(0).toString(16).padStart(4,"0")}`;
}
