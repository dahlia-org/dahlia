import type { Agent, AssistantRequests } from "./assistant";
import type { OpenAgentLink } from "./agent-link";
import type { ShowCanvasRequest } from "./canvas-link";
import type { ChatDraftRequests } from "./chat-draft";
import type { PluginChatRequests } from "./chat-plugins";
import type { ChatAddress, OutboxRequests } from "./chat-queue";
import type { AutoReviewRequests, GatewayRequests } from "./gateway";
import type { LibraryRequests } from "./library";
import type { PreferenceRequests } from "./preferences";
import type { Request, RequestClient } from "./request";
import type { TaskRequests } from "./tasks";

export type ChatLocation=ChatAddress & {position?:number};
export type ChatWindowEntry={location:ChatLocation;workspace:string;agent?:Agent;meeting?:string;configured:boolean};
export type MainDestination={view:"chat"|"inbox"|"settings";location:ChatLocation};

export type ChatServices=PluginChatRequests & OpenAgentLink & ShowCanvasRequest & ChatDraftRequests & OutboxRequests & Pick<AssistantRequests,
  "incomingRunPage"|"openRelated"|"stopThreadRun"|"delegationDetails"|"chatOperations"|"noticeWorkPage"|"cancelGreeting"|
  "saveAgentModels"|"mySkills"|"saveSkill"|"skillVersion"|"learn"|"previewReference"|"chatImage"|"sendChat"|"retryChat"|"chatProgress"|
  "interrupt"|"reviewTool"|"setChatApproval"|"delegationPage"|"delegationResult"|"stopDelegation"|"conversations"|"refreshChat"|"markChatRead"|"searchChats"|"updateThread"|"placeThreads"> &
  Pick<LibraryRequests,"search"> & Pick<TaskRequests,"changeTask"|"moveWorker"|"resolveTask"> &
  Pick<PreferenceRequests,"models"> & Pick<GatewayRequests,"gateways"> & AutoReviewRequests;
type ChatClipboardRequests={copyChatText:Request<{text:string}>};
export type ChatClient=RequestClient<ChatServices & ChatClipboardRequests>;

export type ChatWindowRequests=ChatClipboardRequests & {
  mainChat:Request<ChatLocation,ChatWindowEntry & {detached:boolean}>;
  chatWindows:Request<{},ChatLocation[]>;
  openChatWindow:Request<ChatLocation>;
  reclaimChat:Request<ChatAddress>;
};
export type DetachedRequests=ChatClipboardRequests & {
  windowChat:Request<{},ChatWindowEntry>;
  selectWindowChat:Request<Pick<ChatLocation,"thread"|"position">,boolean>;
  showMain:Request<Pick<MainDestination,"view">>;
  openGatewaySettings:Request<{},boolean>;
};
