import type { Job, MeetingEdit, MeetingPage, State } from "../contract/api";
import type { Store } from "../storage/store";
import type { Media } from "../platform/media";

export class Meetings {
  private job?: Job;
  private running?: Promise<void>;
  private closing = false;
  private draft?: MeetingPage;
  private stopCapture?: () => void;
  private failures = new Map<string, string>();
  private transcription?: AbortController;
  private captureTask?: Promise<void>;
  private selector?: AbortController;

  constructor(
    private store: Store,
    private media: Pick<Media, "record" | "transcribe" | "screenshot">,
    private changed: (id: string) => void,
  ) {}

  newDraft(): State {
    this.draft = {id:crypto.randomUUID(), title:"", note:"", created:Date.now()};
    return this.state(this.draft.id);
  }

  private draftFor(id?: string) {
    return this.draft?.id === id ? this.draft : undefined;
  }

  state(id?: string): State {
    const selected = id ?? this.job?.meeting;
    const details = this.store.details(selected);
    const meeting = details.meeting ?? this.draftFor(selected) ?? null;
    return { ...details, meeting, job: this.job, error: this.failures.get(meeting?.id ?? "") };
  }

  edit(edit: MeetingEdit) {
    const draft = this.draftFor(edit.id);
    this.store.edit(edit, draft);
    if (draft && (edit.title.trim() || edit.note.trim())) this.draft = undefined;
  }

  record(id: string) {
    if (this.closing || this.job) throw new Error("録音または文字起こしが進行中です。");
    const draft = this.draftFor(id);
    const recording = this.store.begin(id, draft);
    if (draft) this.draft = undefined;
    this.start(id, recording, "starting");
  }

  transcribe(id: string, recording: string) {
    if (this.closing || this.job) throw new Error("録音または文字起こしが進行中です。");
    this.start(id, recording, "transcribing");
  }

  private start(id: string, recording: string, phase: "starting" | "transcribing") {
    const cwd = this.store.directory(id, recording);
    this.failures.delete(id);
    const job: Job = { meeting: id, recording, phase };
    this.job = job;
    this.running = this.process(job, cwd).catch(error => {
      this.failures.set(id, this.transcription?.signal.aborted ? "文字起こしを中止しました。" : String(error.message ?? error));
    }).finally(() => {
      this.transcription = undefined;
      this.job = undefined;
      this.running = undefined;
      this.stopCapture = undefined;
      this.changed(id);
    });
  }

  shutdown() {
    if (!this.closing) {
      this.closing = true;
      this.transcription?.abort();
      this.selector?.abort();
      if (this.job?.phase === "recording") this.stopCapture?.();
    }
    if (!this.captureTask) return this.running;
    return Promise.allSettled([this.running, this.captureTask]);
  }

  cancel(recording: string) {
    if (this.job?.recording !== recording || !this.transcription) throw new Error("文字起こし中ではありません。");
    this.transcription.abort();
  }

  stop(recording: string) {
    if (this.job?.phase !== "recording" || this.job.recording !== recording || !this.stopCapture) {
      throw new Error("指定された録音は進行中ではありません。");
    }
    this.job.phase = "stopping";
    const ended = Date.now();
    this.stopCapture();
    this.store.stopped(recording, ended);
  }

  private async process(job: Job, cwd: string) {
    if (job.phase === "starting") {
      let finished = false;
      try {
        await this.media.record(cwd, stop => {
          if (this.closing) return stop();
          this.stopCapture = stop;
          job.started = Date.now();
          job.phase = "recording";
          this.store.started(job.recording, job.started);
          this.changed(job.meeting);
        });
        finished = true;
      } finally {
        this.store.finish(job.recording, finished ? "finished" : "interrupted");
      }
      if (this.closing) return;
      this.store.directory(job.meeting, job.recording);
      job.phase = "transcribing";
      this.changed(job.meeting);
    }
    this.transcription = new AbortController();
    const { signal } = this.transcription;
    const lines = await this.media.transcribe(cwd, signal);
    signal.throwIfAborted();
    this.store.save(job.recording, lines);
  }

  async capture(id: string) {
    const draft = this.draftFor(id);
    if (!draft) this.store.requireMeeting(id);
    if (this.closing || this.captureTask) throw new Error("撮影中または終了処理中です。");
    this.selector = new AbortController();
    this.captureTask = this.media.screenshot(this.selector.signal).then(({jpeg,created}) => {
      this.store.addShot(id, jpeg, created, draft);
      if (draft && this.draft === draft) this.draft = undefined;
      this.changed(id);
    }).finally(() => {
      this.selector = undefined;
      this.captureTask = undefined;
    });
    return this.captureTask;
  }
}
