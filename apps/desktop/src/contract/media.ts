import type { InputId } from "./ids";
import type { Request } from "./request";
import type { RecordingChoices, RecordingSetup } from "./recording-preferences";
import type { LanguageDetection } from "./recognition";

export type Permission = "microphone" | "systemAudio" | "screen" | "calendar";
export type RequestablePermission = Extract<Permission, "microphone" | "calendar">;
export type PermissionStatus = Record<Permission, "granted" | "denied" | "notDetermined" | "restricted" | "requiresReview">;
export type Microphone = {
  id: string; name: string; isDefault?: boolean;
  builtInVolume?: {value?: number; adjustable: boolean};
};
export type InputVolumeChange = {id: string; useDefault: boolean; expected: number; value: number};
export type CaptionLanguages = {locale: string; target?: string};
type LanguageAvailability = "installed" | "missing" | "unsupported";
export type CaptionLanguageStatus = {speech: LanguageAvailability; translation?: LanguageAvailability};
export type MicrophoneRequests = {
  microphones: Request<{}, Microphone[]>;
  setInputVolume: Request<InputVolumeChange>;
  openSoundInput: Request<{}>;
};
export type DeviceRequests = MicrophoneRequests & {
  captionLanguages: Request<CaptionLanguages, CaptionLanguageStatus>;
  permissions: Request<{}, PermissionStatus>;
  requestPermission: Request<{pane: RequestablePermission}, PermissionStatus>;
  openPrivacy: Request<{pane: Permission}>;
};
export type Crop = {left:number; top:number; right:number; bottom:number};
export type ShotRevision = {id:string; shot:string; version:number};
export type ImageProgress = {
  token:string; stage:"device"|"model"; status:"queued"|"running"|"waiting"|"failed"|"interrupted";
  attempts:number; automatic:boolean;
};
export type ImageJobAction = ShotRevision & {token:string; action:"stop"|"retry"};
export type CaptureWindow = {id:number; pid:number; name:string};
export type WindowTarget = Pick<CaptureWindow,"id" | "pid">;
export type CaptureTarget = "display" | WindowTarget;
export function isWindowTarget(value:unknown):value is WindowTarget {
  if (!value || typeof value!=="object") return false;
  const {id,pid} = value as WindowTarget;
  return Number.isSafeInteger(id) && id>0 && id<=0xffffffff && Number.isSafeInteger(pid) && pid>0 && pid<=0x7fffffff;
}
export type Shot = {
  id: string; created: number; recording: InputId<"recording"> | null; offsetMs: number | null; caption?: string; hidden?: boolean;
  version: number; crop: Crop | null; recognized: boolean;
  processing?: ImageProgress; analysis?: {provider:string;model:string;caption:boolean};
};

export type AudioInput = "mic" | "system";
export type InputSelection = {source:AudioInput; enabled:boolean; microphone?:string};
export type AudioLevels = Partial<Record<AudioInput, number>>;
export type Utterance = { source: AudioInput | null; startMs: number | null; endMs: number | null; text: string };
export function validLine(line: Utterance) {
  return typeof line?.text === "string" && !!line.text.trim() && (line.source === "mic" || line.source === "system") &&
    Number.isSafeInteger(line.startMs) && Number.isSafeInteger(line.endMs) &&
    line.startMs !== null && line.endMs !== null && line.startMs >= 0 && line.endMs >= line.startMs;
}
export const linePageCharacters = 4096;
export type LineCursor = { ordinal: number; offset: number };
export type LineHit = LineCursor & {recording:InputId<"recording">; revision:string};
export type LinePage = { lines: Utterance[]; next?: LineCursor };
export type ConfirmedCursor = {direction:"before" | "after"; position:number};
export type ConfirmedLine = {position:number; source:AudioInput; text:string};
export type ConfirmedPage = {lines:ConfirmedLine[]; earlier:boolean; newer:boolean};
export type TranscriptRevision = { id: string; created: number | null; number: number; live?:number };
export type TranscriptionFailure = {
  languageDetection: LanguageDetection;
  attempt: string; status: "stalled" | "failed" | "cancelled" | "interrupted"; locale: string; stallMinutes: number;
};
export type PendingRecording = {
  id: InputId<"meeting">; title: string; recording: InputId<"recording">; created: number; failure?: TranscriptionFailure;
};
export type Recording = {
  id: InputId<"recording">; created: number; audio: boolean; audioProblem?: string; missingTrack?: string; interrupted: boolean;
  revisions: TranscriptRevision[]; failure?: TranscriptionFailure;
};
export type RecordingJob = {
  source?: "both" | AudioInput;
  inputs?: {revision:string; microphone:string; pending?:AudioInput};
  recovery?: {source:AudioInput; id:string; pending:boolean};
  inputGap?: boolean;
  automatic?: {id:string; target:"display" | "window" | "selecting"; window?:WindowTarget};
  analyzeCaptures?: boolean;
  live?: RecordingJob["source"];
  captionOverlay?: {id:string; ready:boolean};
  captionLocale?: string;
  resumeCaptionLocale?: string;
  captionControl?: {revision:string; pending:boolean; locales:string[]};
  canvasThread?: string;
  meeting: InputId<"meeting">;
  recording: InputId<"recording">;
  started?: number;
  phase: "starting" | "recording" | "stopping" | "transcribing";
};

export type CaptionText = {mic?:string; system?:string; translationUnavailable?:boolean};

export type RecordingControls = {
  changeInput: Request<InputSelection & {recording:InputId<"recording">; expected:string}>;
  changeCaptions: Request<{recording:InputId<"recording">; expected:string; locale:string | null; resumeOnly?:boolean}>;
  setCaptionOverlay: Request<{recording:InputId<"recording">; action:"show"} | {recording:InputId<"recording">; action:"hide"; overlay:string}>;
  resumeInput: Request<{recording:InputId<"recording">; interruption:string}>;
  stop: Request<{recording:InputId<"recording">}>;
  cancel: Request<{recording:InputId<"recording">}>;
  captureWindows: Request<{recording:InputId<"recording">}, CaptureWindow[]>;
  startAutomatic: Request<{recording:InputId<"recording">; target:CaptureTarget; expected?:string}>;
  stopAutomatic: Request<{recording:InputId<"recording">; capture:string}>;
  captions: Request<{recording:InputId<"recording">}, CaptionText>;
  inputLevels: Request<{recording:InputId<"recording">}, AudioLevels>;
  liveCanvas: Request<{recording:InputId<"recording">; enabled:boolean}>;
};

type CanvasDestination = {provider:string; model:string};
export type PanelSetup = RecordingSetup & {captionLocales:string[]; canvasDestination?:CanvasDestination};
export type CanvasDefault = {enabled:false} | {enabled:true; confirmed:CanvasDestination};
export type RecordingSetupRequests = MicrophoneRequests & {
  recordingSetup: Request<{}, PanelSetup>;
  configureRecording: Request<{expected:RecordingSetup; choices:RecordingChoices; canvas?:CanvasDefault}, PanelSetup>;
};

export type RecordingRequests = RecordingControls & {
  record: Request<{id:InputId<"meeting">; expected?:RecordingSetup}>;
  confirmedHead: Request<{recording:InputId<"recording">}, number>;
  confirmed: Request<{recording:InputId<"recording">; cursor?:ConfirmedCursor}, ConfirmedPage>;
  transcribe: Request<{id:InputId<"meeting">; recording:InputId<"recording">; locale?:string; summarize?:boolean; retryAttempt?:string}>;
  pendingRecordings: Request<{offset:number}, {items:PendingRecording[]; more:boolean}>;
  dismissTranscription: Request<{attempt:string}>;
  lines: Request<{id:string; revision:string; cursor?:LineCursor}, LinePage>;
  locateLine: Request<{id:string; query:string}, LineHit | null>;
};
