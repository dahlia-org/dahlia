import type { RecordingJob } from "../contract/media";
import { callNotificationsEnabled } from "../contract/meeting-notification";
import type { Preferences } from "../contract/preferences";
import { observeCallActivity, type CallActivity } from "../platform/audio-activity";

const maxSampleGap = 2500;

export class CallArrivalTracker {
  readonly mode = "notify";
  private previous?: Set<string>;
  private last = 0;

  sample(snapshot: CallActivity, now: number) {
    const previous = now - this.last <= maxSampleGap ? this.previous : undefined;
    this.last = now;
    this.previous = snapshot ? new Set(snapshot.active) : undefined;
    if (previous && snapshot?.active.some(name => !previous.has(name))) return "notify";
  }
}

export class AutoStopTracker {
  readonly mode = "stop";
  private eligibleSince = new Map<string, number>();
  private qualified = false;
  private absentSince?: number;
  private last = 0;

  sample(snapshot: CallActivity, now: number) {
    if (!snapshot || now - this.last > maxSampleGap) {
      this.eligibleSince.clear();
      this.absentSince = undefined;
    }
    this.last = now;
    if (!snapshot) return;
    if (!this.qualified) {
      for (const name of this.eligibleSince.keys()) {
        if (!snapshot.eligible.includes(name)) this.eligibleSince.delete(name);
      }
      for (const name of snapshot.eligible) {
        const start = this.eligibleSince.get(name);
        if (start === undefined) this.eligibleSince.set(name, now);
        else if (now - start >= 30_000) this.qualified = true;
      }
    }
    if (!this.qualified || snapshot.active.length) {
      this.absentSince = undefined;
      return;
    }
    this.absentSince ??= now;
    if (now - this.absentSince >= 4000) return "stop";
  }
}

type MonitorSettings = Pick<Preferences,"autoStop"|"meetingDetection"|"notifyCall">;

export function callMonitorKey(job:Pick<RecordingJob,"phase"|"recording">|undefined,settings:MonitorSettings) {
  if (job) return settings.autoStop && job.phase==="recording" ? job.recording : undefined;
  return callNotificationsEnabled(settings) ? "idle" : undefined;
}

export class CallMonitor {
  private key?: string;
  private controller?: AbortController;
  private closed = false;

  constructor(private helper:string, private notify:()=>void, private stop:(recording:string)=>void, private clear:()=>void) {}

  sync(job: RecordingJob|undefined, settings: MonitorSettings) {
    if (this.closed) return;
    const key = callMonitorKey(job,settings);
    if (this.key===key) return;
    this.controller?.abort();
    this.clear();
    this.key = key;
    if (!key) return;
    const recording = job?.recording;
    const tracker = recording ? new AutoStopTracker() : new CallArrivalTracker();
    const controller = this.controller = new AbortController();
    void observeCallActivity(this.helper,tracker.mode,controller.signal,snapshot=>{
      if (controller.signal.aborted) return;
      const action = tracker.sample(snapshot,performance.now());
      if (recording && action==="stop") this.stop(recording);
      if (!recording && !snapshot?.active.length) this.clear();
      if (!recording && action==="notify") this.notify();
    }).catch(()=>{
      if (controller.signal.aborted) return;
      this.clear();
      this.key = undefined;
      console.warn("Meeting detection unavailable");
    });
  }

  shutdown() {
    this.closed = true;
    this.controller?.abort();
  }
}
