import { transcribeRecording, transcriptionSettings, type SessionSettings } from "./recording-transcription";
import type { Occurrence } from "../contract/calendar";
import type { CaptureTarget, ConfirmedCursor, RecordingControls, RecordingJob } from "../contract/media";
import type { CaptureEvents } from "../platform/audio-capture";
import type { CaptionDisplay } from "../platform/floating-captions";
import type { Store } from "../storage/store";
import type { TranscriptionInput } from "../storage/recordings";
import type { Media } from "../platform/media";
import type { MeetingWindowSearch } from "../platform/meeting-links";
import type { LiveCanvas } from "./live-canvas";
import type { MeetingDrafts } from "./meeting-drafts";
import type { MeetingErrors } from "./meeting-errors";
import { notifyObserver } from "./notify-observer";
import { RecordingMonitor } from "./recording-monitor";
import { AutomaticCapture } from "./automatic-capture";
import type { SpeechDirectory } from "./speech-directory";
import type { SummaryAutomation } from "../contract/ai-preferences";

type RecordingStoreAccess = Pick<Store,"library"|"preferences"|"recordings"|"live"|"beginRecording"|"saveCapture">;
export type MeetingChange = (id:string, kind:"recordingStatus"|"recordings"|"playback"|"content"|"status"|"meeting")=>void;
type RecordingInput = {directory:string; conference?:MeetingLaunch};
export type MeetingLaunch = {occurrence: Occurrence; open: () => Promise<void>; follow: MeetingWindowSearch};

export type RecordingServices = {
  errors: MeetingErrors;
  stopMicrophoneTest?: () => Promise<void> | undefined;
  speech?:SpeechDirectory;
  displayCaptions?: CaptionDisplay;
  transcribed?: (id: string, settings: SummaryAutomation) => void;
  recordingEventsReady?: () => void;
  imageConnection?: () => string|undefined;
  canvas?: LiveCanvas;
};

export class RecordingJobs {
  private job?: RecordingJob;
  private running?: Promise<void>;
  private closing = false;
  private stopCapture?: () => void;
  private transcription?: AbortController;
  private autoCapture?: AutomaticCapture;
  private monitor?: RecordingMonitor;

  constructor(private store:RecordingStoreAccess,private media:Pick<Media,"record"|"transcribe"|"watch"|"captureWindows">,
    private drafts:Pick<MeetingDrafts,"find"|"saved">,private changed:MeetingChange,private services:RecordingServices,
    private playing:()=>boolean) {}

  get isClosing() { return this.closing; }
  get active() { return this.job; }

  captureSharing(enabled:boolean) {
    if (this.job && this.job.analyzeCaptures!==enabled) {
      this.job.analyzeCaptures=enabled;
      this.changed(this.job.meeting,"recordingStatus");
    }
  }

  requireRecordable() {
    if (this.closing || this.job) throw new Error("録音または文字起こしが進行中です。");
    if (this.playing()) throw new Error("再生を停止してから録音してください。");
  }

  record(id: string, launch?: MeetingLaunch | Pick<MeetingLaunch,"occurrence">) {
    this.requireRecordable();
    if (this.store.library.metadata(id).trashed) throw new Error("会議を復元してから録音してください。");
    const draft = this.drafts.find(id);
    const settings = this.store.preferences.recording();
    const {recording, directory} = this.store.beginRecording(id, draft, settings.source, launch?.occurrence);
    if (draft) this.drafts.saved(draft);
    const job: RecordingJob = {meeting:id, recording, phase:"starting", source:settings.source,analyzeCaptures:settings.analyzeCaptures};
    const conference = launch && "open" in launch ? launch : undefined;
    this.startJob(job, {directory,conference}, settings);
    if (draft) this.changed(id, "meeting");
  }

  private prepareCapture(job: RecordingJob, settings: SessionSettings) {
    return new AutomaticCapture(job, settings, this.media, this.services.errors, () => this.changed(job.meeting, "recordingStatus"),
      frame => {
        this.store.saveCapture(job.meeting,frame,this.services.imageConnection?.());
        this.changed(job.meeting, "content");
      });
  }

  private async openConference(job: RecordingJob, launch: MeetingLaunch) {
    try { await launch.open(); }
    catch {
      if (this.job !== job || this.closing) return;
      this.services.errors.report(job.meeting, "conference", "会議リンクを開けませんでした。録音の状態を確認し、参加し直してください。", job.recording);
      this.changed(job.meeting, "recordingStatus");
    }
  }

  captions(recording:string) {
    if (this.job?.recording !== recording || this.job.phase !== "recording") return {};
    return this.monitor?.captions.lines() ?? {};
  }

  setCaptionOverlay(input:RecordingControls["setCaptionOverlay"]["params"]) {
    this.recordingMonitor(input.recording).captions.setOverlay(input);
  }

  changeCaptions(input:RecordingControls["changeCaptions"]["params"]) {
    return this.recordingMonitor(input.recording).captions.change(input);
  }

  inputLevels(recording:string) {
    if (this.job?.recording !== recording || this.job.phase !== "recording") return {};
    return this.monitor?.inputLevels() ?? {};
  }

  confirmedHead(recording:string) {
    return this.job?.liveDraft && this.job.recording === recording ? this.store.live.head(recording) : 0;
  }

  confirmedLines(recording:string, cursor?:ConfirmedCursor) {
    if (!this.job?.liveDraft || this.job.recording !== recording) return {lines:[],earlier:false,newer:false};
    return this.store.live.page(recording,cursor);
  }

  private screenFor(recording: string) {
    if (this.closing || this.job?.phase !== "recording" || this.job.recording !== recording || !this.autoCapture) {
      throw new Error("録音状況を確認してください。");
    }
    return this.autoCapture;
  }

  captureWindows(recording: string) {
    return this.screenFor(recording).windows();
  }

  startAutomatic(recording: string, target: CaptureTarget, expected?: string) {
    this.screenFor(recording).start(target,expected);
  }

  stopAutomatic(recording: string, capture: string) {
    if (this.job?.automatic && this.job.recording === recording && this.job.automatic.id === capture) this.autoCapture?.stop();
  }

  transcribe(id: string, recording: string, locale?:string, summarize = false, retryAttempt?: string) {
    if (this.closing || this.job) throw new Error("録音または文字起こしが進行中です。");
    if (this.store.library.metadata(id).trashed) throw new Error("会議を復元してから文字起こししてください。");
    const settings = this.store.preferences.recording();
    const retry = transcriptionSettings(this.store.recordings,settings,this.services.speech,recording,locale,summarize,retryAttempt);
    const input = this.store.recordings.beginTranscription(id, recording, retry);
    this.startJob({meeting:id, recording, phase:"transcribing"}, input, retry);
  }

  private startJob(job: RecordingJob, input: RecordingInput | TranscriptionInput, settings: SessionSettings) {
    const id = job.meeting;
    this.job = job;
    this.running = this.runJob(job, input, settings).catch(error => {
      const source = job.phase === "starting" ? "start" : job.phase === "transcribing" ? "transcription" : "recording";
      this.services.errors.report(id, source, error instanceof Error ? error.message : String(error));
    }).finally(() => {
      this.transcription = undefined;
      this.job = undefined;
      this.running = undefined;
      this.stopCapture = undefined;
      this.changed(id, "recordings");
    });
    this.changed(id, "recordings");
  }

  shutdown() {
    if (!this.closing) {
      this.closing = true;
      this.transcription?.abort();
      this.autoCapture?.stop();
      this.monitor?.stopInputs();
      if (this.job?.phase === "recording") this.stopCapture?.();
    }
    return this.running;
  }

  cancel(recording: string) {
    if (this.job?.recording !== recording || !this.transcription) throw new Error("文字起こし中ではありません。");
    this.transcription.abort();
  }

  liveCanvas(recording:string, enabled:boolean) {
    const {canvas} = this.services;
    if (enabled===false) return canvas?.stop(recording);
    if (enabled!==true || !canvas || this.job?.phase!=="recording" || this.job.recording!==recording) {
      throw new Error("指定された録音は進行中ではありません。");
    }
    canvas.enable(this.job);
    this.changed(this.job.meeting, "recordingStatus");
  }

  private recordingMonitor(recording:string) {
    if (this.closing || this.job?.phase!=="recording" || this.job.recording!==recording || !this.monitor) {
      throw new Error("指定された録音は進行中ではありません。");
    }
    return this.monitor;
  }

  resumeInput(recording:string, interruption:string) {
    return this.recordingMonitor(recording).inputs.resumeInput(interruption);
  }

  changeInput(input:RecordingControls["changeInput"]["params"]) {
    return this.recordingMonitor(input.recording).inputs.change(input);
  }

  stop(recording: string) {
    if (this.job?.phase !== "recording" || this.job.recording !== recording || !this.stopCapture) {
      throw new Error("指定された録音は進行中ではありません。");
    }
    const ended = Date.now();
    this.stopping(this.job,this.stopCapture);
    this.store.recordings.stopped(recording, ended);
  }

  private stopping(job:RecordingJob,stop?:()=>void) {
    if (job.phase!=="recording") return;
    job.phase="stopping";
    this.monitor?.stopInputs();
    this.autoCapture?.stop();
    stop?.();
    this.changed(job.meeting,"recordingStatus");
  }

  private recordingEvents(meeting:string,saved:boolean) {
    if (!saved) this.services.errors.report(meeting,"recordingEvents","録音の通知を保存できませんでした。必要なタスクを手動で依頼してください。");
    else notifyObserver("Recording delivery",()=>this.services.recordingEventsReady?.());
  }

  private async recordAudio(job: RecordingJob, {directory,conference}:RecordingInput, settings: SessionSettings) {
    const {canvas, errors} = this.services;
    let finished = false;
    try {
      this.autoCapture = this.prepareCapture(job, settings);
      errors.clear(job.meeting, "conference");
      if (conference && settings.screenshotWindow) void this.autoCapture.follow(conference.follow);
      const capture = this.captureAudio(job, directory, settings);
      if (conference && !settings.screenshotWindow) void this.openConference(job, conference);
      await capture;
      finished = !!job.started && !this.monitor?.inputs.interrupted;
    } finally {
      const addedSource = this.monitor?.inputs.addedSource;
      notifyObserver("Recording monitor",()=>this.monitor?.stop());
      notifyObserver("Automatic capture",()=>this.autoCapture?.stop());
      this.autoCapture = undefined;
      this.monitor = undefined;
      notifyObserver("Canvas",()=>canvas?.freeze(job));
      try {
        const result=this.store.recordings.finish(job.recording,finished ? "finished" : "interrupted",{
          expectJournal:job.liveDraft, addedSource, autoTranscribe:settings.autoTranscribe,
        });
        if (!result.liveComplete) errors.report(job.meeting, "liveTranscript", "ライブ初版の保存を確認できません。音声を残しています。再文字起こししてください。");
        if (result.status==="finished" && job.started) this.recordingEvents(job.meeting,result.eventsSaved);
      }
      catch (error) { canvas?.disable(job.meeting); throw error; }
    }
  }

  private async captureAudio(job:RecordingJob, cwd:string, settings:SessionSettings) {
    const {canvas,errors} = this.services;
    const monitor = this.monitor = new RecordingMonitor(job, this.store.live, (source, message) => {
      errors.report(job.meeting, source, message, job.recording);
      this.changed(job.meeting, "recordingStatus");
    }, restored=>{
      if (restored) errors.clear(job.meeting,restored);
      if (restored === "mic" || restored === "system") errors.clear(job.meeting,"inputChange");
      this.changed(job.meeting,"recordingStatus");
    },this.services.displayCaptions);
    const ready: CaptureEvents["ready"] = (stop, commands) => {
      if (this.closing) return stop();
      this.stopCapture = stop;
      job.started = Date.now();
      job.phase = "recording";
      job.liveDraft = settings.liveDraft;
      const saved=this.store.recordings.started(job.recording,job.started);
      errors.clear(job.meeting, "start");
      errors.clear(job.meeting, "inputChange");
      errors.clear(job.meeting, "captionChange");
      notifyObserver("Canvas",()=>canvas?.begin(job, settings.liveCanvas));
      this.recordingEvents(job.meeting,saved);
      monitor.ready(settings, cwd, commands, this.services.speech?.locales);
      this.autoCapture!.ready();
    };
    const stoppingTest = this.services.stopMicrophoneTest?.();
    if (stoppingTest) {
      await stoppingTest;
      if (this.closing) return;
    }
    await this.media.record(cwd,settings,{
      ready, draining:()=>this.stopping(job), resumed:monitor.inputs.resumed, level:monitor.level,
      inputChanged:monitor.inputs.acknowledged, trackFailed:monitor.inputs.failed,
      caption:monitor.captions.receive, captionsChanged:monitor.captions.acknowledged,
      speechWarning:monitor.speechWarning,
    });
  }

  private async runJob(job: RecordingJob, input: RecordingInput | TranscriptionInput, settings: SessionSettings) {
    if ("recording" in input) return this.transcribeAudio(job,input,settings);
    if (settings.liveCanvas) settings = {...settings, liveDraft:true};
    await this.recordAudio(job, input, settings);
    if (this.closing || !settings.autoTranscribe) return;
    job.phase = "transcribing";
    const transcription = this.store.recordings.beginTranscription(job.meeting, job.recording, settings);
    this.changed(job.meeting, "recordingStatus");
    return this.transcribeAudio(job,transcription,settings);
  }

  private async transcribeAudio(job:RecordingJob, input:TranscriptionInput, settings:SessionSettings) {
    this.transcription = new AbortController();
    return transcribeRecording(this.store.recordings,this.media,this.services,job,input,settings,this.transcription.signal,()=>this.closing);
  }
}
