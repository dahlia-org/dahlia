import type { Crop, ImageJobAction, ShotRevision } from "../contract/media";
import { ModelUnavailable, RuntimeUnavailable } from "../contract/provider";
import { screenshotEncoding } from "../contract/recording-preferences";
import type { Media } from "../platform/media";
import type { ImageJob } from "../storage/image-jobs";
import type { Store } from "../storage/store";
import type { CaptureAnalysis } from "./image-analysis";

type Stage=ImageJob["stage"];
type Active={job:ImageJob;controller:AbortController};

export class Images {
  private editor?:AbortController;
  private active=new Map<Stage,Active>();
  private timer?:ReturnType<typeof setTimeout>;
  private closed=false;
  private started=false;
  private reconcile=false;

  constructor(private store: Pick<Store,"backups"|"imageJobs"|"imageAnalysis"|"imageBytes"|"editImage"|"requireImageVersion"|"preferences">,private media:Pick<Media,"analyze">,private changed:(id:string)=>void,
    private analysis?:CaptureAnalysis) {}

  get processing() { return !!this.editor || this.active.size>0; }

  refresh(preferences=false) {
    if (this.closed) return;
    this.started=true;
    this.reconcile ||= preferences;
    for (const {job,controller} of this.active.values()) {
      if (!this.valid(job)) controller.abort();
    }
    this.schedule(0);
  }

  private valid(job:ImageJob) {
    return this.store.imageJobs.current(job) && (job.stage==="device" || job.destination===this.analysis?.destination());
  }

  private schedule(delay:number) {
    clearTimeout(this.timer);
    if (!this.started || this.closed || !Number.isFinite(delay)) return;
    this.timer=setTimeout(()=>this.drain(),Math.max(0,delay));
  }

  private drain() {
    if (this.closed) return;
    if (this.store.backups.snapshotInProgress) return this.schedule(500);
    const jobs=this.store.imageJobs;
    if (this.reconcile) {
      jobs.reconcile(this.analysis?.destination() ?? null);
      this.reconcile=false;
    }
    let next=Infinity;
    for (const stage of ["device","model"] as const) {
      if (this.active.has(stage) || (stage==="device" ? this.editor : !this.analysis)) continue;
      const job=jobs.claim(stage);
      if (!job) { next=Math.min(next,jobs.nextDue(stage) ?? Infinity); continue; }
      const controller=new AbortController();
      this.active.set(stage,{job,controller});
      void this.runImageJob(job,controller.signal).catch(()=>console.warn("Screenshot processing failed"));
    }
    this.schedule(next-Date.now());
  }

  private async runImageJob(job:ImageJob,cancel:AbortSignal) {
    const jobs=this.store.imageJobs;
    const signal=AbortSignal.any([cancel,AbortSignal.timeout(job.stage==="device" ? 24_000 : 90_000)]);
    try {
      if (!this.valid(job)) { jobs.discard(job); return; }
      this.changed(job.id);
      if (job.stage==="model") {
        const {model,result}=await this.analysis!.run(job,signal);
        await this.readyToWrite();
        signal.throwIfAborted();
        if (!this.valid(job)) { jobs.discard(job); return; }
        this.store.imageAnalysis.save(job,model,result);
      }
      else {
        const {text}=await this.media.analyze(this.store.imageBytes(job.id,job.shot),null,signal);
        await this.readyToWrite();
        signal.throwIfAborted();
        jobs.recognized(job,text);
      }
    } catch (error) {
      await this.readyToWrite();
      if (this.closed) return;
      if (!this.valid(job) || cancel.aborted) jobs.discard(job);
      else jobs.defer(job,error instanceof ModelUnavailable || error instanceof RuntimeUnavailable ? "waiting" : "error");
    } finally {
      this.active.delete(job.stage);
      if (!this.closed) {
        this.schedule(0);
        this.changed(job.id);
      }
    }
  }

  private async readyToWrite() {
    while (!this.closed && this.store.backups.snapshotInProgress) await Bun.sleep(50);
  }

  control(input:ImageJobAction) {
    this.store.requireImageVersion(input);
    this.store.imageJobs.control(input);
    this.refresh();
    this.changed(input.id);
  }

  removeAnalysis(input:ShotRevision) {
    this.store.requireImageVersion(input);
    this.store.imageAnalysis.remove(input);
    this.changed(input.id);
  }

  async edit({id,shot,version,crop}:ShotRevision & {crop:Crop|null}) {
    if (this.closed || this.editor) throw new Error("画像を処理中です。しばらくしてから再試行してください。");
    this.store.requireImageVersion({id,shot,version});
    const stopped=this.store.imageJobs.stopForEdit(shot);
    const controller=this.editor=new AbortController();
    try {
      for (const running of this.active.values()) if (running.job.shot===shot) running.controller.abort();
      if (stopped) this.changed(id);
      const original=this.store.imageBytes(id,shot,true);
      const signal=AbortSignal.any([controller.signal,AbortSignal.timeout(24_000)]);
      const encoding=screenshotEncoding(this.store.preferences.read());
      const {image,text}=await this.media.analyze(original,crop && {crop,encoding},signal);
      await this.readyToWrite();
      signal.throwIfAborted();
      this.store.editImage(id,shot,version,crop,image,text);
      this.changed(id);
      return text;
    } finally { this.editor=undefined; this.schedule(0); }
  }

  shutdown() {
    this.closed=true;
    clearTimeout(this.timer);
    this.editor?.abort();
    for (const {controller} of this.active.values()) controller.abort();
  }
}
