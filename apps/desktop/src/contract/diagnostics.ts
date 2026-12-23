import type { Request } from "./request";

export const diagnosticEvents = [
  "launch", "starting", "recording", "stopping", "transcribing", "finished",
  "updateAvailable", "updateReady",
  "issue:start", "issue:recording", "issue:mic", "issue:system", "issue:inputChange", "issue:liveTranscript",
  "issue:captionOverlay", "issue:captionChange", "issue:automaticCapture", "issue:conference", "issue:transcription",
  "issue:playback", "issue:summary", "issue:liveCanvas", "issue:recordingEvents",
] as const;

export type DiagnosticEvent = typeof diagnosticEvents[number];
export type DiagnosticEntry = { at: number; event: DiagnosticEvent };
export type DiagnosticSnapshot = { revision: number; entries: DiagnosticEntry[]; temporary: boolean };
export type AudioUsage = { input: string[]; output: string[] };
export type AudioTransition = { at: number; app: string; direction: keyof AudioUsage; active: boolean; initial: boolean };
export type UsageSnapshot = { current?: AudioUsage; changes: AudioTransition[] };

export type DiagnosticRequests = {
  diagnosticLog: Request<{ revision?: number }, DiagnosticSnapshot | null>;
  clearDiagnosticLog: Request<{}, DiagnosticSnapshot>;
  copyDiagnosticLog: Request<{ text: string }>;
  startAudioUsage: Request<{ id: string }>;
  audioUsage: Request<{ id: string }, UsageSnapshot | null>;
  stopAudioUsage: Request<{ id: string }>;
};
