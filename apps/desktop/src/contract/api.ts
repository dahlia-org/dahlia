export type Meeting = { id: string; title: string; created: number };
export type MeetingPage = Meeting & { note: string };
export type MeetingEdit = Pick<MeetingPage, "id" | "title" | "note">;
export type Utterance = { source: "mic" | "system" | null; startMs: number | null; endMs: number | null; text: string };
export type LineCursor = { ordinal: number; offset: number };
export type LinePage = { lines: Utterance[]; next?: LineCursor };
export type Revision = { id: string; created: number | null };
export type Recording = {
  id: string; created: number; audio: boolean; audioProblem?: string; missingTrack?: string; interrupted: boolean;
  revisions: Revision[];
};
export type Shot = { id: string; created: number; recording: string | null; offsetMs: number | null };
export type Job = {
  meeting: string;
  recording: string;
  started?: number;
  phase: "starting" | "recording" | "stopping" | "transcribing";
};
export type State = {
  workspace: string;
  list: Meeting[];
  meeting: MeetingPage | null;
  recordings: Recording[];
  shots: Shot[];
  job?: Job;
  error?: string;
};

export type API = {
  bun: {
    requests: {
      state: { params: { id?: string }; response: State };
      draft: { params: {}; response: State };
      recover: { params: { workspace: string; page: MeetingPage }; response: void };
      cancel: { params: { recording: string }; response: void };
      edit: { params: MeetingEdit; response: void };
      record: { params: { id: string }; response: void };
      stop: { params: { recording: string }; response: void };
      transcribe: { params: { id: string; recording: string }; response: void };
      lines: { params: { id: string; revision: string; cursor?: LineCursor }; response: LinePage };
      capture: { params: { id: string }; response: void };
      image: { params: { id: string; shot: string }; response: string };
    };
    messages: {};
  };
  webview: { requests: {}; messages: { changed: { id: string } } };
};

type Requests = API["bun"]["requests"];
export type Client = {
  [K in keyof Requests]: (params: Requests[K]["params"]) => Promise<Requests[K]["response"]>;
};
