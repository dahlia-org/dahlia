import type { FollowUpMode, MemoryPreferences, SummaryStyle } from "./ai-preferences";
import type { AgentAvatar } from "./agent-avatar";
import type { Request } from "./request";
import type { ProjectFilter } from "./search";
import type { ChatCursor, ChatProgress } from "./chat-progress";
import type { ChatWork, NoticeWorkPage, OperationPage } from "./chat-work";
import type { ModelChoice } from "./provider";
import type { AgentModelEdits, AgentModelState } from "./agent-model";
import type { ScheduleDraft, WorkerSummary, WorkerThread } from "./tasks";
import type { AgentToolPolicy } from "./agent-tools";
import type { ServiceSelection } from "./gateway";
import type { ApprovalChange, ApprovalMode, ToolReview } from "./tool-review";
import type { Delegation, DelegationCard, DelegationPage } from "./delegations";
import type { ThreadOrigin, ThreadRun, ThreadRunPage } from "./thread-runs";
import type { SummaryImageReview, SummaryImageSelection } from "./summary-images";
import type { Skill, SkillDraft, SkillEntry, SkillPolicy, SkillVersion } from "./agents";

export const subscriptions = {"openai-codex":"ChatGPT",anthropic:"Claude"};
export type Subscription = keyof typeof subscriptions;
export type ModelKeyProvider = {provider:string; saved:boolean};
export type SubscriptionRequests = {
  modelKeyProviders: Request<{},ModelKeyProvider[]>;
  changeModelKey: Request<{provider:string;key:string|null}>;
  signedIn: Request<{},Subscription[]>;
  signIn: Request<{provider:Subscription}>;
  cancelSignIn: Request<{}>;
  signOut: Request<{provider:Subscription}>;
};
export type SummaryBatch = {
  runId:string; total:number; saved:number; failures:{id:string;message:string}[]; status:"running"|"stopping"|"stopped"|"finished";
};
export type SummaryTask = {
  id:string; runId:string; batch:boolean; stage:"preparing"|"images"|"writing"|"stopping"|"stopped"|"failed";
};
export type Thread = {
  id:string; title:string; archived:boolean; worker?:WorkerThread; last?:number; updated?:number; lastReplyAt?:number;
  settled?:boolean; activity?:"pending"|"running"; unreadReply?:string; hasHelpers?:boolean;
};
export type ThreadMark = Pick<Thread,"id"|"last"> & {worker?:Pick<WorkerThread,"revision"|"placement">};
export const chatImageLimits = {count:10, inputBytes:25*1024*1024, totalBytes:25*1024*1024} as const;
export type ChatImages = {provider:string; model:string; jpegs:string[]};
export type StoredImages = {group:string; count:number};
export type ChatRetry = {position:number; attempt:string};
export type ChatFailure = {attempt:string; status:"interrupted"|"cancelled"|"failed"; detail?:string; retry?:ChatRetry};
export type ChatCompaction = {summary:string; before:number; after:number};
export type AgentTurn = "notice" | "greeting";
export type GreetingStatus = "pending" | "changed" | "failed";
export type Message = {
  role:"user"|"assistant"; body:string; created:number; agentTurn?:AgentTurn; threadOrigin?:ThreadOrigin;
  freshSession?:true; steer?:true; images?:StoredImages; compaction?:ChatCompaction; restarted?:number;
};
export type DisplayMessage=Message & {
  work?:ChatWork[];
  helpers?:DelegationCard[];
  requests?:ThreadRun[]; notice?:Pick<ThreadRun,"status"|"finished"> & {source?:string};
};
export function chatCommand(prompt:string) {
  const name=/^\/(learn|compact|clear)(?:\s|$)/.exec(prompt.trimStart())?.[1];
  if (name==="learn" || name==="compact" || name==="clear") return name;
}
export type ChatDestination = ModelChoice & {agentRevision?:number;accountRevision?:number;memoryRevision?:number};
type ChatDirectory = {threads:Thread[]; agentThread?:string};
export type Conversation = ChatDirectory & {
  messages:DisplayMessage[]; before?:number; last?:number; nextBefore?:number;
  visibleReply?:{index:number;attempt:string};
  defaultModel?:ModelChoice; choice?:ModelChoice; accountRevision?:number; calendarEnabled?:boolean; agentMemory?:boolean; memoryRevision?:number;
  followUp?:FollowUpMode; steerAttempt?:string; compacting?:boolean; canCompact?:boolean;
  running:boolean; activeThread?:string; runId?:string; started?:number; atCapacity?:boolean; waitingForModel?:boolean; agentTurn?:AgentTurn;
  agentTurnModel?:ModelChoice; greetingStatus?:GreetingStatus;
  incomingRuns?:ThreadRunPage;
  noticeWork?:NoticeWorkPage;
  failure?:ChatFailure; review?:ToolReview; approval?:ApprovalMode; workerLimit?:ApprovalMode; reviewing?:boolean; workers?:WorkerSummary[]; delegations?:DelegationPage;
};
export type ChatTarget = {id:string; scope?:"personal" | "agent"};
type RelatedChat=ChatTarget & {thread:string;parent:string;destination:string;run:string};
export const chatUpdateLimit=32;
export type ChatUpdate=ChatDirectory & {atCapacity:boolean;page?:Omit<Conversation,keyof ChatDirectory>};

export function preferredThread({agentThread,activeThread,threads}: ChatDirectory & Pick<Conversation,"activeThread">) {
  return agentThread ?? activeThread ?? threads.find(item=>!item.archived && !item.settled)?.id ?? "";
}
export type ChatSearch = ProjectFilter & {
  query:string; target?:ChatTarget; from?:number; until?:number; offset?:number;
  surface?:"sidebar"|"history"|"references";
};
export type ChatHit = {
  thread:string; title:string; updated:number; archived:boolean; target:ChatTarget; label?:string;
  position?:number; matchText?:string; excerpt?:string;
};
export type ReferenceSource = {id:string; kind:"summary"|"transcript"; position?:never} | {id:string; kind:"thread"; position?:number};
export type ReferenceSnapshot = ReferenceSource & {digest:string};
export type ReferencePreview = {digest:string; title:string; date:string; body:string; count?:number; limited?:boolean};
export type ChatRequest = ChatTarget & {
  prompt:string; thread?:string; freshSession?:true; references?:ReferenceSnapshot[];
  searchMeetings?:boolean|"recentProjects"|"withCanvas"; followTranscript?:true; external?:ServiceSelection;
};
export type ManualQuestion = ChatRequest & {images?:ChatImages};
export type ChatSubmission = ManualQuestion & {choice?:ModelChoice|null; expected?:ChatDestination; initialApproval?:ApprovalMode};
export type ChatInstruction = ManualQuestion & {thread:string; attempt:string; expected:ChatDestination};
export type Generation = ChatRequest & {
  operation: "summary" | "chat" | "canvas"; base?: string | null; detail?:SummaryStyle; imageSelection?:SummaryImageSelection;
};
export const emptyMemory = "# MEMORY.md\n\n## Facts\n\n## Preferences\n\n## Commitments\n";
export type Agent = Partial<AgentAvatar> & {
  id:string; name:string; soul:string; skills:Skill[]; memory:string; remember:boolean; dreaming:boolean;
  paused:boolean; language:string; revision:number; bundle?:{skills:string[]; tools:AgentToolPolicy}; workerDenied?:string[] | null;
  smartRouting?:boolean; workerApproval?:ApprovalMode;
};
export type AgentRemoval = {id: string; revision: number; trashHome: boolean};
export type AgentIdentity = Pick<Agent,"id"|"name"|"avatar"|"color">;
export type MemoryStatus = MemoryPreferences & {agents:Pick<Agent,"id"|"name"|"dreaming"|"paused">[]};
export type AssistantRequests = {
  mySkills:Request<{},SkillEntry[]>;
  setSkillPolicy:Request<SkillPolicy & {name:string;revision:number}>;
  skillVersion:Request<{name:string;revision:number},SkillVersion>;
  saveSkill:Request<SkillDraft & {archived?:boolean}>;
  learn:Request<ChatTarget & {thread?:string;prompt:string;expected?:ChatDestination},SkillDraft>;
  describeImage:Request<{id:string;shot:string;version:number;provider:string;model:string;fallback?:ModelChoice},string>;
  stopDescription:Request<{id:string;shot:string}>;
  reviewSummaryImages:Request<{id:string},SummaryImageReview>;
  previewSummaryImage:Request<{id:string;shot:string;revision:string},string>;
  generate: Request<Generation, string>;
  previewReference: Request<ReferenceSource,ReferencePreview>;
  prepareChatImage: Request<{data:string},string>;
  chatImage: Request<ChatTarget & {thread:string; group:string; index:number},string>;
  sendChat: Request<ChatSubmission & {draft?:string}, string>;
  cancelGreeting: Request<{id:string;thread:string}>;
  compactChat: Request<ChatSubmission & {thread:string},"compacted"|"unchanged">;
  steerChat: Request<ChatInstruction, boolean>;
  retryChat: Request<ChatTarget & ChatRetry & Pick<ChatSubmission,"choice"|"expected"> & {thread:string}, string>;
  shareSummary: Request<{id:string; summary:string; transcript:string; external:ServiceSelection},string>;
  createCanvas: Request<{id:string; prompt:string},string>;
  chatProgress: Request<ChatTarget & {thread:string; cursor?:ChatCursor},ChatProgress|null>;
  chatOperations: Request<ChatTarget & {thread:string;attempt:string;before?:number},OperationPage>;
  noticeWorkPage: Request<ChatTarget & {thread:string;before:string},NoticeWorkPage>;
  summarizeMany: Request<{ids:string[];detail?:SummaryStyle;summaryImages?:boolean}>;
  stopBatch: Request<{runId:string}>;
  dismissBatch: Request<{runId:string}>;
  dismissSummaryTask: Request<{id:string;runId:string}>;
  interrupt: Request<ChatTarget & {runId:string; thread?:string}>;
  reviewTool: Request<ChatTarget & {thread:string; review:string; allow:boolean}>;
  pendingChatReviews: Request<{},ChatHit[]>;
  setChatApproval: Request<ChatTarget & {thread:string} & ApprovalChange>;
  delegationPage:Request<ChatTarget & {thread:string;before?:string},DelegationPage>;
  delegationDetails:Request<ChatTarget & {thread:string;task:string},Delegation>;
  delegationResult:Request<ChatTarget & {thread:string;task:string;page:number},string>;
  stopDelegation:Request<ChatTarget & {thread:string;task:string;notification:boolean}>;
  incomingRunPage:Request<ChatTarget & {thread:string;before:string},ThreadRunPage>;
  openRelated:Request<RelatedChat>;
  stopThreadRun:Request<RelatedChat & {notification:boolean}>;
  conversations: Request<ChatTarget & {thread?:string; before?:number}, Conversation>;
  refreshChat: Request<ChatTarget & {thread:string; before?:number; changed:string[]; includePage:boolean},ChatUpdate>;
  markChatRead: Request<ChatTarget & {thread:string; attempt:string}>;
  searchChats: Request<ChatSearch,{items:ChatHit[];more:boolean}>;
  updateThread: Request<ChatTarget & {thread:string; title?:string; archived?:boolean}>;
  placeThreads: Request<ChatTarget & {threads:ThreadMark[]; settled:boolean},string[]>;
  agents: Request<{},Agent[]>;
  agentRoster: Request<{},AgentIdentity[]>;
  currentAgentThread: Request<{id:string},string>;
  agentProfile: Request<{id:string},Agent>;
  memoryStatus: Request<{},MemoryStatus>;
  agentModels: Request<{id?:string},AgentModelState>;
  saveAgentModels: Request<{id:string} & AgentModelEdits,string>;
  saveAgentIdentity: Request<Required<AgentIdentity> & {revision:number},string>;
  saveWorkerApproval: Request<{id:string} & ApprovalChange,string>;
  saveAgent: Request<Omit<Agent,"workerApproval"> & AgentModelEdits & {initialSchedules?: ScheduleDraft[]; greeting?:ChatDestination; workerApprovalEdit?:ApprovalChange},string>;
  removeAgent: Request<AgentRemoval>;
};
