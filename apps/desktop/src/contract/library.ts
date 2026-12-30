import type { InputId } from "./ids";
import type { PendingRecording, Recording, RecordingJob, Shot, ShotRevision } from "./media";
import type { SummaryStyle } from "./ai-preferences";
import type { SummaryImageCoverage } from "./summary-images";
import type { ModelChoice } from "./provider";
import type { Request } from "./request";
import type { LinkedEventInfo, Occurrence } from "./calendar";
import type { ProjectFilter, SearchField, TagLookup } from "./search";
import type { MeetingSelectionRequests } from "./meeting-selection";
import type { LabelEdit, SavedLabels } from "./meeting-labels";
import type { ProjectAppearance } from "./project-appearance";

export type Meeting = { id: InputId<"meeting">; title: string; created: number };
export type MeetingPage = Meeting & { note: string; checkpoint?: string; initialProject?: string; initialOccurrence?: Occurrence };
export type MeetingField = "title" | "note";
export type PendingMeetingEdit = MeetingPage & {only?: MeetingField};
export type MeetingEdit = Omit<PendingMeetingEdit, "created" | "initialProject" | "initialOccurrence">;
export type NoteCopy = { workspace: string; copy: MeetingEdit };
export type NoteCopyResult = { status: "saved"; id: string } | { status: "invalidFormat" } | { status: "conflict" };
export type MeetingError = { id: string; message: string; checkAccess?: boolean };
export type MeetingErrorRequests = {
  dismissMeetingError: Request<{id: string; errorId: string}>;
};
export type Project = { id: string; name: string; instructions: string; appearance?: ProjectAppearance; pinned?: true };
export type ProjectActivity = {id: string; count: number; latest: number};
export type ProjectMeeting = {id: string; title: string; date: number};
export type ProjectDay = {day: number; count: number; meetings: ProjectMeeting[]};
export const unassigned = "unassigned";
export const projectPageSize = 40;
export type GoogleStatus = {configured:boolean; email?:string; calendar:boolean; drive:boolean};
export type GoogleAccess = "calendar"|"drive";
export type GoogleRequests = {
  googleStatus: Request<{},GoogleStatus>;
  connectGoogle: Request<{access:GoogleAccess},GoogleStatus>;
  cancelGoogle: Request<{}>;
  disconnectGoogle: Request<{}>;
  googleCalendars: Request<{}, {id:string;title:string}[]>;
};
export type Metadata = {
  labels?: SavedLabels;
  favorite: boolean; trashed: boolean; participants: string; projectId: string | null; event?: LinkedEventInfo;
};
export type MeetingDetail = {
  workspace: string;
  meeting: MeetingPage | null;
  draftEvent?: Occurrence & {participants:string};
  metadata?: Metadata;
  documents?: Record<DocumentKind, string | null>;
  shots: Shot[];
  recordings: Recording[];
  errors: MeetingError[];
};
export type RecordingActivity = {
  job?: RecordingJob;
  transcriptionNotice?: PendingRecording;
};
export type Filter = ProjectFilter & {
  query?: string; tags?: string[]; series?: string; favorite?: boolean; trash?: boolean;
  from?: number; until?: number; offset?: number;
};
export type SearchHit = Meeting & { matched?: SearchField; excerpt?: string; matchText?: string; shot?: string };
export type ImageHit = Meeting & {
  shot: string; captured: number; offsetMs: number | null; source: "ocr" | "caption"; matchText: string; excerpt: string;
};
export type ProjectHit = Pick<Project, "id" | "name"> & {matchText: string};
export type SearchPage<Hit> = {items: Hit[]; more: boolean};
export type SidebarOffsets = {imageOffset?: number; projectOffset?: number};
export type LibraryResults = SearchPage<SearchHit> & {images?: SearchPage<ImageHit>; projects?: SearchPage<ProjectHit>};
export const sidebarPageSize = 40;
export type DocumentKind = "summary" | "canvas";
export type DocumentKey = { id: string; kind: DocumentKind };
export type SummarySource = ModelChoice & {
  detail:SummaryStyle; language:string; revisions:string[]; requested?:ModelChoice; images?:SummaryImageCoverage;
};
export type DocumentPage = {
  current: string | null; currentVersion?:string; body: string; history: {id: string; created: number; origin: string}[];
  source?: SummarySource;
  summaryImageIds?: string[];
  imageMarkdown?: string;
  summaryOnlyImages?: string[];
};
export type DocumentEdit = DocumentKey & { base: string | null; body: string; restoreFrom?:string };
export type LibraryRequests = MeetingSelectionRequests & {
  restoreNoteCopy: Request<NoteCopy, NoteCopyResult>;
  recents: Request<{}, {meetings:Meeting[]; projects:Project[]}>;
  searchTags: Request<TagLookup, SearchPage<string>>;
  search: Request<Filter & SidebarOffsets & {surface?: "sidebar" | "references"}, LibraryResults>;
  project: Request<Omit<Project, "id" | "pinned"> & {id?: string; expected?: Project}, string>;
  pinProject: Request<{id: string; pinned: boolean}>;
  removeProject: Request<{id: string; expected?: Project}>;
  projectActivity: Request<{}, ProjectActivity[]>;
  projectMeetings: Request<{id: string; day?: number; offset: number}, SearchPage<ProjectMeeting>>;
  projectMonth: Request<{id: string; month: number}, ProjectDay[]>;
  organize: Request<{id: string; favorite?: boolean; participants?: string; expectedParticipants?: string; projectId?: string | null; expectedProjectId?: string | null; trashed?: boolean; labels?: LabelEdit}>;
  document: Request<DocumentKey & {revision?: string}, DocumentPage>;
  saveDocument: Request<DocumentEdit, DocumentPage>;
  deleteCanvas: Request<{id:string; base:string}>;
  restoreTranscript: Request<{id: string; recording: string; revision: string}>;
  correctLine: Request<{id: string; recording: string; revision: string; ordinal: number; text: string}>;
  annotate: Request<{id: string; shot: string; caption: string; hidden: boolean}>;
  deleteShots: Request<{id:string; shots:{id:string; version:number}[]}>;
  exportText: Request<{id: string; format: "markdown" | "srt" | "text"}, string>;
};

export type SummaryTarget = {id:string; current:string; revision?:string};
export type SummaryFile = {name:string; token:string; referenceImages?:boolean};
export type DrivePreview = {runId:string; title:string; email:string; images:number; mermaidBlocks:number; digest:string; transcriptDigest?:string};
export type SummaryDriveResult = {href:string;verified:boolean;transcriptVerified?:boolean};
type DriveAttempt = {runId:string;result?:SummaryDriveResult;error?:string};
export type SummaryDriveState = DriveAttempt & {pending:boolean;href?:string;earlierIssues:DriveAttempt[]};
export type SummaryExportRequests = {
  summaryDriveAccount: Request<{loginUntil?:number},string>;
  cancelSummaryDriveLogin: Request<{}>;
  previewSummaryDrive: Request<SummaryTarget, DrivePreview>;
  uploadSummaryDrive: Request<SummaryTarget & Pick<DrivePreview,"email"|"digest"|"transcriptDigest"|"runId">>;
  summaryFile: Request<SummaryTarget, SummaryFile | null>;
  saveSummaryFile: Request<SummaryTarget & {referenceImages?:boolean}, SummaryFile | null>;
  openSummaryFile: Request<SummaryTarget & {token:string; app:"finder" | "obsidian"}>;
  forgetSummaryFile: Request<SummaryTarget & {token:string}>;
};

export type ExportRequests = SummaryExportRequests & {
  copy: Request<LibraryRequests["exportText"]["params"]>;
  copySummary: Request<{html?: string; markdown: string}>;
  saveExport: Request<LibraryRequests["exportText"]["params"], boolean>;
  exportCanvas: Request<{id: string; revision: string; copy: boolean}, boolean>;
  exportImage: Request<ShotRevision & {copy:boolean}, boolean>;
};

// Folder selection can outlive the renderer RPC timeout.
export type FileOperations=Pick<ExportRequests,"saveSummaryFile"|"saveExport"|"exportImage"|"exportCanvas">;
export type FileOperation={ [K in keyof FileOperations]:{method:K;input:FileOperations[K]["params"]} }[keyof FileOperations];
export type FileResult={requestId:string} & ({value:FileOperations[keyof FileOperations]["response"]}|{error:string});
