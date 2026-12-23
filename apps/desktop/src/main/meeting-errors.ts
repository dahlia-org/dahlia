import type { MeetingError, MeetingErrorRequests } from "../contract/library";
import type { RecordingJob } from "../contract/media";
import { notifyObserver } from "./notify-observer";

type Source = "start" | "recording" | "mic" | "system" | "inputChange" | "liveTranscript" | "captionOverlay" | "captionChange" | "automaticCapture" | "conference" |
  "transcription" | "playback" | "summary" | "liveCanvas" | "recordingEvents";

export class MeetingErrors {
  private entries = new Map<string, Map<Source, {error: MeetingError; recording?: string}>>();

  constructor(private notify: (meeting: string) => void, private onIssue?: (source: Source) => void) {}

  report(meeting: string, source: Source, message: string, recording?: string) {
    notifyObserver("Meeting diagnostics",()=>this.onIssue?.(source));
    const errors = this.entries.get(meeting) ?? new Map();
    const checkAccess = source === "start" || source === "mic" || source === "system" || source === "automaticCapture";
    errors.set(source, {recording, error: {id: crypto.randomUUID(), message, checkAccess}});
    this.entries.set(meeting, errors);
  }

  list(meeting?: string) {
    return Array.from(this.entries.get(meeting ?? "")?.values() ?? [], entry => entry.error);
  }

  get(meeting: string, source: Source) {
    return this.entries.get(meeting)?.get(source)?.error;
  }

  forPanel(job: RecordingJob) {
    const errors: MeetingError[] = [];
    for (const source of ["mic", "system", "inputChange", "liveTranscript", "captionOverlay", "captionChange", "automaticCapture", "conference", "liveCanvas"] as const) {
      const entry = this.entries.get(job.meeting)?.get(source);
      if (entry?.recording === job.recording) errors.push(entry.error);
    }
    return errors;
  }

  dismissFromPanel(job: RecordingJob | undefined, input: MeetingErrorRequests["dismissMeetingError"]["params"]) {
    if (job && job.meeting === input.id && this.forPanel(job).some(error => error.id === input.errorId)) this.dismiss(input);
  }

  clear(meeting: string, source: Source) {
    const errors = this.entries.get(meeting);
    if (!errors?.delete(source)) return;
    if (!errors.size) this.entries.delete(meeting);
  }

  dismiss = ({id, errorId}: MeetingErrorRequests["dismissMeetingError"]["params"]) => {
    for (const [source, {error}] of this.entries.get(id) ?? []) {
      if (error.id !== errorId) continue;
      this.clear(id, source);
      this.notify(id);
      return;
    }
  };
}
