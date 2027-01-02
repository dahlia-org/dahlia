import type { Occurrence } from "./calendar";
import type { ChatDestination, ChatTarget, Generation, SummaryBatch, SummaryTask } from "./assistant";
import type { SummaryStyle } from "./ai-preferences";
import type { CalendarSource } from "./calendar-selection";
import type { SummaryDriveState, MeetingDetail, Project, RecordingActivity } from "./library";
import type { Request } from "./request";
import type { JoinPlan } from "./recording-preferences";
import type { ModelChoice } from "./provider";

export type WorkspaceOverview = {
  projects: Project[];
  calendarEnabled: boolean;
  calendarSource: CalendarSource;
  joinPlan: JoinPlan;
  generation: {summaryStyle: SummaryStyle; chatConfigured: boolean; canvasDestination?:ChatDestination; summaryConfigured: boolean; summaryImages: boolean; summaryModel?: ModelChoice};
};

export type MeetingSnapshot = MeetingDetail & {
  summaryDrives?:Record<string,SummaryDriveState>;
  generating?: Generation["operation"];
  generationRunId?: string;
  creatingCanvasThread?: string;
  canvasThread?: string;
  canvasRunning?: boolean;
  canvasRecording?: string;
};

export type ActivitySnapshot = RecordingActivity & {
  batch?: SummaryBatch;
  summaries: SummaryTask[];
  titles: Record<string, string>;
};

export type WorkspaceRequests = {
  workspaceId: Request<{}, string>;
  overview: Request<{}, WorkspaceOverview>;
  activity: Request<{}, ActivitySnapshot>;
  meeting: Request<{id: string}, MeetingSnapshot>;
  draft: Request<{project?: string; occurrence?:Occurrence}, MeetingSnapshot>;
};

export type WorkspaceChange =
  | {kind: "meetings"; ids: string[]}
  | {kind: "projects" | "recentChatModel" | "calendar" | "ranking" | "summaries" | "pending" | "skills" | "plugins" | "chatWindows"}
  | {kind: "preferences"; providerAccounts?: true; agendaUnchanged?: true}
  | {kind: "agents"; id?: string}
  | {kind: "tasks"; agent?: string; result?: boolean}
  | {kind: "conversation"; target: ChatTarget; thread?:string; resolvedDraft?:string}
  | {kind: "chatRead"; target: ChatTarget; thread:string}
  | {kind: "outbox"; target: ChatTarget; thread:string; activityChanged:boolean}
  | {kind: "chatDraft"; target: ChatTarget; thread:string}
  | {kind: "meeting" | "content" | "status" | "recordingStatus" | "recordings" | "canvas"; id: string};
