import type { CalendarEntry } from "../contract/calendar";
import { RecordingJobs, type RecordingServices, type MeetingChange, type MeetingLaunch } from "./recording-jobs";
import { ManualCapture } from "./manual-capture";
import type { MeetingDetail, MeetingEdit, RecordingActivity } from "../contract/library";
import type { CaptureTarget, ConfirmedCursor, RecordingControls } from "../contract/media";
import type { Store } from "../storage/store";
import type { Media } from "../platform/media";
import { MeetingDrafts } from "./meeting-drafts";
import { MeetingPlayback } from "./meeting-playback";
import { MeetingErrors } from "./meeting-errors";
import { notifyObserver } from "./notify-observer";

type MeetingStore = Pick<Store,"library"|"preferences"|"documents"|"recordings"|"live"|"beginRecording"|"details"|"edit"|"materialize"|"requireMeeting"|"saveCapture">;
export type { MeetingLaunch } from "./recording-jobs";

export class Meetings {
  private readonly store: Pick<Store,"recordings"|"preferences"|"details"|"documents"|"library">;
  private readonly changed: MeetingChange;
  private readonly drafts: MeetingDrafts;
  private readonly playback: MeetingPlayback;
  private readonly jobs: RecordingJobs;
  private readonly screenshots: ManualCapture;

  constructor(
    store: MeetingStore,
    media: Pick<Media, "record" | "transcribe" | "screenshot" | "play" | "watch" | "captureWindows">,
    changed: MeetingChange,
    private services: RecordingServices = {errors: new MeetingErrors(id => this.changed(id, "status"))},
  ) {
    this.store = store;
    this.changed = (id,kind)=>notifyObserver(kind,()=>changed(id,kind));
    this.drafts = new MeetingDrafts(store);
    this.playback = new MeetingPlayback(store.recordings,media,services.errors,id=>this.changed(id,"playback"));
    this.jobs = new RecordingJobs(store,media,this.drafts,this.changed,services,()=>!!this.playback.state);
    this.screenshots = new ManualCapture(store,media,this.drafts,this.changed,services.imageConnection);
  }

  newDraft(project?:string, item?:CalendarEntry) { return this.detail(this.drafts.create(project,item)); }

  materializeMeeting(id:string) {
    if (this.drafts.materialize(id)) this.changed(id,"meeting");
  }

  get active() { return this.jobs.active; }
  get busy() { return !!(this.active || this.playback.state || this.screenshots.busy); }

  expireAudio(now=Date.now()) {
    if (!this.jobs.isClosing && !this.active && !this.playback.state) this.store.recordings.retention.expire(this.store.preferences.read().retentionDays,now);
  }

  state(id?: string) {
    return {...this.detail(id ?? this.active?.meeting), ...this.activity()};
  }

  activity(): RecordingActivity {
    return {job: this.active, playback: this.playback.state, transcriptionNotice: this.store.recordings.transcriptions.notice()};
  }

  detail(selected?: string): MeetingDetail {
    const details = this.store.details(selected);
    const meeting = details.meeting ?? this.drafts.find(selected) ?? null;
    const documents = details.meeting && {summary:this.store.documents.current({id:details.meeting.id,kind:"summary"}),
      canvas:this.store.documents.current({id:details.meeting.id,kind:"canvas"})};
    const item = meeting && !details.meeting && this.store.library.draftEvent(meeting);
    const draftEvent = item ? {event:item.event,start:item.start,participants:this.store.library.eventParticipants(item)} : undefined;
    return { ...details, meeting, draftEvent, documents:documents ?? undefined,
      errors: this.services.errors.list(meeting?.id) };
  }

  edit(edit:MeetingEdit) { this.drafts.edit(edit); }

  play(id:string, recording:string, offset:number) {
    if (this.jobs.isClosing || this.active || !Number.isSafeInteger(offset) || offset < 0) throw new Error("再生を開始できません。");
    this.playback.play(id,recording,offset);
  }

  stopPlayback() { this.playback.stop(); }

  capture(id:string) { return this.screenshots.capture(id,this.jobs.isClosing); }

  shutdown() {
    this.stopPlayback();
    const recording = this.jobs.shutdown();
    const capture = this.screenshots.shutdown();
    return capture ? Promise.allSettled([recording,capture]) : recording;
  }

  captureSharing(enabled:boolean) { return this.jobs.captureSharing(enabled); }
  requireRecordable() { return this.jobs.requireRecordable(); }
  record(id: string, launch?: MeetingLaunch | Pick<MeetingLaunch,"occurrence">) { return this.jobs.record(id,launch); }
  captions(recording:string) { return this.jobs.captions(recording); }
  setCaptionOverlay(input:RecordingControls["setCaptionOverlay"]["params"]) { return this.jobs.setCaptionOverlay(input); }
  changeCaptions(input:RecordingControls["changeCaptions"]["params"]) { return this.jobs.changeCaptions(input); }
  inputLevels(recording:string) { return this.jobs.inputLevels(recording); }
  confirmedHead(recording:string) { return this.jobs.confirmedHead(recording); }
  confirmedLines(recording:string, cursor?:ConfirmedCursor) { return this.jobs.confirmedLines(recording,cursor); }
  captureWindows(recording: string) { return this.jobs.captureWindows(recording); }
  startAutomatic(recording: string, target: CaptureTarget, expected?: string) { return this.jobs.startAutomatic(recording,target,expected); }
  stopAutomatic(recording: string, capture: string) { return this.jobs.stopAutomatic(recording,capture); }
  transcribe(id: string, recording: string, locale?:string, summarize = false, retryAttempt?: string) { return this.jobs.transcribe(id,recording,locale,summarize,retryAttempt); }
  cancel(recording: string) { return this.jobs.cancel(recording); }
  liveCanvas(recording:string, enabled:boolean) { return this.jobs.liveCanvas(recording,enabled); }
  resumeInput(recording:string, interruption:string) { return this.jobs.resumeInput(recording,interruption); }
  changeInput(input:RecordingControls["changeInput"]["params"]) { return this.jobs.changeInput(input); }
  stop(recording: string) { return this.jobs.stop(recording); }
}
