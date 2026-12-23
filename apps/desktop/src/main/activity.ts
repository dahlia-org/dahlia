import type { RecordingJob } from "../contract/media";
import { callNotificationsEnabled } from "../contract/meeting-notification";
import type { Preferences } from "../contract/preferences";
import { observeInput, type Snapshot } from "../platform/activity";

export class ActivityTracker {
  private previous?: Set<string>;
  private since = new Map<string,number>();
  private watching = new Set<string>();
  private absent?: number;
  private last?: number;

  sample(snapshot:Snapshot, now:number) {
    if (!snapshot || (this.last !== undefined && now-this.last>2500)) {
      this.since.clear();
      this.absent = undefined;
      this.previous = undefined;
    }
    this.last = now;
    if (!snapshot) return;
    const active = new Set(snapshot.active);
    const appeared = this.previous && snapshot.active.some(name=>!this.previous!.has(name));
    this.previous = active;
    for (const name of this.since.keys()) if (!snapshot.eligible.includes(name)) this.since.delete(name);
    for (const name of snapshot.eligible) {
      const start = this.since.get(name) ?? now;
      this.since.set(name,start);
      if (now-start>=30_000) this.watching.add(name);
    }
    if (active.size || !this.watching.size) this.absent = undefined;
    else {
      this.absent ??= now;
      if (now-this.absent>=4000) return "stop";
    }
    if (appeared) return "notify";
  }
}

type MonitorSettings = Pick<Preferences,"autoStop"|"meetingDetection"|"notifyCall">;

export function activityMode(job:Pick<RecordingJob,"phase"|"recording">|undefined,settings:MonitorSettings) {
  if (job) return settings.autoStop && job.phase==="recording" ? job.recording : undefined;
  return callNotificationsEnabled(settings) ? "idle" : undefined;
}

export class ActivityMonitor {
  private mode?: string;
  private controller?: AbortController;
  private closed = false;

  constructor(private helper:string, private notify:()=>void, private stop:(recording:string)=>void, private clear:()=>void) {}

  sync(job: RecordingJob|undefined, settings: MonitorSettings) {
    if (this.closed) return;
    const mode = activityMode(job,settings);
    if (this.mode===mode) return;
    this.controller?.abort();
    this.clear();
    this.mode = mode;
    if (!mode) return;
    const recording = job?.recording;
    const tracker = new ActivityTracker();
    const controller = this.controller = new AbortController();
    void observeInput(this.helper,!!recording,controller.signal,snapshot=>{
      if (controller.signal.aborted) return;
      const action = tracker.sample(snapshot,performance.now());
      if (recording && action==="stop") this.stop(recording);
      if (!recording && !snapshot?.active.length) this.clear();
      if (!recording && action==="notify") this.notify();
    }).catch(()=>{
      if (controller.signal.aborted) return;
      this.clear();
      this.mode = undefined;
      console.warn("Meeting detection unavailable");
    });
  }

  shutdown() {
    this.closed = true;
    this.controller?.abort();
  }
}
