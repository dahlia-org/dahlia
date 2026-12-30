import type { ModelChoice } from "./provider";
import type { MeetingSearchName } from "./agent-tools";
import type { Request } from "./request";
import type { CalendarRule } from "./calendar-signals";

export const weekdays = ["sunday", "monday", "tuesday", "wednesday", "thursday", "friday", "saturday"] as const;
export const meetingSignals = ["meetingStarted","meetingEnded","meetingAfterTranscript"] as const;
export const chatScheduleTriggers = [...weekdays,"cron","interval","daily","weekday","weeklyReview","rollingReview","preparation","started","finished",...meetingSignals] as const;
export type Trigger = typeof chatScheduleTriggers[number] | "calendar";
export function isMeetingSignal(trigger:Trigger):trigger is typeof meetingSignals[number] {
  return meetingSignals.some(signal=>trigger===signal);
}
export function runsInHome(trigger:Trigger) {
  return !isMeetingSignal(trigger) && trigger!=="rollingReview";
}

export type ScheduleDraft = {name?:string; trigger:Trigger; minutes:number; prompt:string; cron?:string; calendar?:CalendarRule};
export function validateScheduleName(name: unknown) {
  if (name !== undefined && (typeof name !== "string" || name.length > 80 || /[\p{Cc}\p{Zl}\p{Zp}]/u.test(name))) {
    throw new Error("予定名は80文字以内の1行で入力してください。");
  }
}
export type ScheduleInput = ScheduleDraft & {agent:string; needsModel?:boolean};
export type Schedule = ScheduleInput & {homeContext?:number;id:string; due:number|null; enabled:boolean};
export type ReminderDraft = {at:number; note:string};
export type Reminder = ReminderDraft & {id:string;homeContext?:number};
export type TaskNotice = "question" | "suggestion" | "report";
export type TaskResolution = "done" | "dismissed";
export type WorkerPlacement = "active" | "settled" | "continued" | "settling";
export type TaskMode = "manual" | "automatic";
export type ManualDestination = ModelChoice & {connection:string};
export const taskDestinationChanged="送信先を確認できないため送信していません。接続とモデルを確認して再試行してください。";
export type Task = {homeContext?:number;id:string; agent:string; prompt:string; meeting:string|null; thread:string|null; created:number;
  placement:WorkerPlacement; resolution:TaskResolution|null; searchGrant:string|null; origin:TaskMode; runMode:TaskMode; waitingForRecording?:boolean; calendarRetryAt?:number|null;
  revision:number; notice:TaskNotice | "dismissed"; preview?:string | null; waiting?:boolean; hold?:"paused"|"revoked"|null;
  status:"pending"|"running"|"completed"|"failed"|"cancelled"; seen:boolean; error:string};
export type InboxFilter = "all" | "unread" | "active" | "resolved";
export type InboxQuery = {agent?: string; filter?: InboxFilter; before?: string; task?:string};
export type QueuedRequest={runId:string; preview:string; provider:string; model:string; created:number};
export type RelatedTask = {id:string; thread:string; title:string};
export type InboxTask = Task & {executionModel?:ModelChoice | null; retryDestination?:ManualDestination;
  resultPosition?:number;
  calendarNote?:string|null;
  hasCalendarPage?:boolean; hasIntakeLink?:boolean; queued?:QueuedRequest[]; related?:RelatedTask[]};
export type InboxPage = {tasks: InboxTask[]; schedules: Schedule[]; reminders: Reminder[]; pendingRecordings:number; next?: string; calendarEnabled?:boolean};
export type InboxCounts = {total: number; byAgent: Record<string, number>};
export type WorkerSummary = Pick<Task,"id"|"status"|"notice"|"created"|"thread"|"resolution"> & {title:string; runId:string};
type Target = {agent:string; id:string};
export type WorkerThread = Pick<Task,"id" | "revision" | "placement" | "status" | "notice" | "seen" | "resolution">;
export type ResolutionChange = Target & Pick<WorkerThread,"revision"|"placement"|"status"> & {
  expected:TaskResolution|null; resolution:TaskResolution|null;
};
export function workerActive(worker: Pick<Task,"status">) {
  return worker.status === "pending" || worker.status === "running";
}
export function workerSettled(worker?: WorkerThread) {
  return !!worker && !workerActive(worker) && (worker.placement === "settled" || worker.placement === "settling");
}
export type TaskReply = Target & {revision: number} & (
  | {action: "answer" | "followUp"; prompt: string}
  | {action: "accept" | "dismiss"}
);
export type PersonalDraft=ScheduleDraft & {at?:number};
export type PersonalSchedule=PersonalDraft & {id:string;revision:number;enabled:boolean;due:number|null;thread:string|null;status:"ready"|"running"|"done"|"failed"};

export type TaskRequests = {
  personalSchedules: Request<{},PersonalSchedule[]>;
  savePersonalSchedule: Request<PersonalDraft & {previous?:{id:string;revision:number}}>;
  changePersonalSchedule: Request<{id:string;revision:number;action:"pause"|"resume"|"delete"}>;
  inbox: Request<InboxQuery, InboxPage>;
  inboxCounts: Request<{}, InboxCounts>;
  assignTask: Request<{agent: string; prompt: string; meetingTools?:readonly MeetingSearchName[]}, string>;
  replyTask: Request<TaskReply>;
  cancelQueuedRequest: Request<Target & {runId:string}>;
  previewCron: Request<{cron:string},number|null>;
  schedule: Request<ScheduleInput & {id?: string; previous?:Schedule; expectedAutomatic?:ModelChoice|null},string>;
  saveReminder: Request<ReminderDraft & {agent:string; replace?:string},string>;
  cancelReminder: Request<Target>;
  changeSchedule: Request<Target & {action:"pause"|"resume"|"delete"|"run"}>;
  changeTask: Request<Target & {action:"seen"|"unread"|"retry"|"cancel";revision?:number; expected?:ManualDestination}>;
  moveWorker: Request<Target & {revision:number; placement:WorkerPlacement; settled:boolean}>;
  resolveTask: Request<ResolutionChange>;
};
