import type { CalendarDirectoryRequests, CalendarRequests } from "./calendar";
import type { ExportRequests, GoogleRequests, LibraryRequests, MeetingEdit, MeetingError, MeetingErrorRequests, PendingMeetingEdit } from "./library";
import type { Crop, DeviceRequests, ImageJobAction, RecordingControls, RecordingJob, RecordingRequests, RecordingSetupRequests, ShotRevision } from "./media";
import type { RecordingSetup, RecordingStart } from "./recording-preferences";
import type { RequestClient } from "./request";
import type { MicrophoneTestRequests } from "./microphone-test";
import type { DiagnosticRequests } from "./diagnostics";
import type { RankingRequests } from "./search-benchmark";
import type { DictionaryRequests } from "./search-dictionary";
import type { ChatFileRequests } from "./chat-files";
import type { PiLaunchRequests } from "./pi-launch";
import type { PluginChatRequests, PluginSettingsRequests } from "./chat-plugins";
import type { WebRequests } from "./web-access";
import type { ViewRequests } from "./agent-views";
import type { AgentPackageRequests } from "./agent-packages";
import type { BackupRequests } from "./backups";
import type { StorageRequests } from "./volume";
import type { AssistantRequests, SubscriptionRequests } from "./assistant";
import type { GatewayRequests } from "./gateway";
import type { IntakeRequests } from "./intake";
import type { McpConfigRequest, PreferenceRequests } from "./preferences";
import type { SettingsDestination } from "./setting-navigation";
import type { ActivitySnapshot, MeetingSnapshot, WorkspaceChange, WorkspaceOverview, WorkspaceRequests } from "./workspace";
import type { TaskRequests } from "./tasks";
import type { ItemRequests } from "./inbox-items";
import type { AgentEventRequests } from "./agent-events";
import type { CanvasImage, CanvasRender } from "./canvas";
import type { CanvasWindowSource, ShowCanvasRequest } from "./canvas-link";
import type { AppearanceMessages, AppearanceRequests } from "./appearance";
import type { UpdateRequests, UpdateStatus } from "./updates";
import type { OutboxRequests } from "./chat-queue";
import type { ChatDraftRequests } from "./chat-draft";
import type { ChatServices, ChatWindowRequests, DetachedRequests, MainDestination } from "./chat-window";
import type { CopyAgentLink, OpenAgentLink } from "./agent-link";

export type State = WorkspaceOverview & MeetingSnapshot & ActivitySnapshot & {
  libraryRevision: number;
  searchRevision: number;
  pendingRevision: number;
};

export type API = {
  bun: {
    requests: RecordingSetupRequests & PluginChatRequests & PluginSettingsRequests & WebRequests & PiLaunchRequests & ChatFileRequests & DiagnosticRequests & MicrophoneTestRequests & ShowCanvasRequest & ChatWindowRequests & ChatDraftRequests & OutboxRequests & UpdateRequests & AppearanceRequests & LibraryRequests & MeetingErrorRequests & ExportRequests & PreferenceRequests & McpConfigRequest & AssistantRequests & SubscriptionRequests & GatewayRequests &
      RankingRequests & DictionaryRequests & CalendarDirectoryRequests & CalendarRequests & GoogleRequests & StorageRequests & BackupRequests & TaskRequests & ItemRequests & AgentEventRequests & IntakeRequests & ViewRequests & AgentPackageRequests & DeviceRequests & RecordingRequests & WorkspaceRequests & OpenAgentLink & CopyAgentLink & {
      takeAgentChat: {params:{}; response:string|null};
      recover: { params: { workspace: string; page: PendingMeetingEdit }; response: void };
      edit: { params: MeetingEdit; response: void };
      copyCanvasLink: {params:{id:string}; response:void};
      interruptCanvas: {params:{id:string};response:void};
      capture: { params: { id: string }; response: void };
      image: {params:ShotRevision & {original?:boolean};response:string};
      editImage: {params:ShotRevision & {crop:Crop|null};response:string};
      controlImageJob: {params:ImageJobAction;response:void};
      removeImageAnalysis: {params:ShotRevision;response:void};
      imageText: {params:ShotRevision;response:string};
    };
    messages: {};
  };
  webview: { requests: {
    renderCanvas: {params: CanvasRender; response: CanvasImage};
    revealSetting: {params: SettingsDestination; response: boolean};
    canReload: {params: {lock?: boolean}; response: boolean};
  }; messages: AppearanceMessages & ChatMessages & { updateChanged: {status:UpdateStatus}; openMeeting: {id?:string;start:RecordingStart}; showMain:MainDestination; agentChatPending:{} } };
};

type ChatMessages={changed:WorkspaceChange;newChat:{}};

export type ChatWindowAPI={
  bun:{requests:AppearanceRequests & ChatServices & DetachedRequests;messages:{}};
  webview:{requests:Pick<API["webview"]["requests"],"canReload">;messages:AppearanceMessages & ChatMessages};
};

export type AgentViewAPI = {bun:{requests:AppearanceRequests & CopyAgentLink & Pick<ViewRequests,"agentFile"|"openViewLink"> & {
  entry:{params:{};response:{id:string;path:string}};
};messages:{}};webview:{requests:{};messages:AppearanceMessages}};
export type CanvasAPI = {
  bun: {requests:AppearanceRequests & Pick<ViewRequests,"openViewLink"> & {
    source:{params:{};response:CanvasWindowSource}; copyCanvasLink:{params:{};response:void};
  }; messages:{}};
  webview: {requests:{}; messages:AppearanceMessages & {refresh:{}}};
};
export type PanelAPI = {
  bun: {requests: AppearanceRequests & RecordingControls & RecordingSetupRequests & MeetingErrorRequests & {
    active: {params:{}; response:(RecordingJob & {errors: MeetingError[]}) | null};
    showMeeting: {params:{start?:RecordingSetup}; response:void};
    photograph: {params:{recording:string}; response:void};
  }; messages:{}};
  webview: {requests:{}; messages:AppearanceMessages & {recordingSetupChanged:{}}};
};
export type PanelClient = RequestClient<PanelAPI["bun"]["requests"]>;
export type Client = RequestClient<API["bun"]["requests"]>;
