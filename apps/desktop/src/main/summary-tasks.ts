import { validateSummaryStyle, type AIPreferences } from "../contract/ai-preferences";
import type { AssistantRequests, Generation, SummaryBatch, SummaryTask } from "../contract/assistant";
import { requireMeetingSelection } from "../contract/meeting-selection";
import type { Store } from "../storage/store";

type Generate = (input: Generation, options: {batchSignal: AbortSignal; driveRevision:number; settings: AIPreferences}) => Promise<string>;
type BatchRequest = AssistantRequests["summarizeMany"]["params"];
const recentResultLimit = 12;

export class SummaryCanceled extends Error {
  constructor() { super("要約を中止しました"); }
}

export class SummaryTasks {
  private active = new Map<string, SummaryTask>();
  private results = new Map<string, SummaryTask>();
  private batch?: SummaryBatch;
  private controller?: AbortController;

  constructor(private store: Pick<Store,"preferences"|"documents">, private notify: () => void) {}

  private changed() {
    try { this.notify(); } catch { console.warn("Summary activity unavailable"); }
  }

  get busy() { return !!this.controller; }

  snapshot() {
    return {batch:this.batch, summaries:[...this.active.values(), ...[...this.results.values()].reverse()]};
  }

  track({id, runId}: {id: string; runId: string}, signal: AbortSignal, batch: boolean) {
    this.results.delete(id);
    const update = (stage: SummaryTask["stage"]) => {
      this.active.set(id, {id, runId, batch, stage});
      this.changed();
    };
    const stopping = () => update("stopping");
    signal.addEventListener("abort", stopping, {once:true});
    update(signal.aborted ? "stopping" : "preparing");
    return {
      progress: (stage: "images" | "writing") => {
        if (!signal.aborted && this.active.get(id)?.runId === runId) update(stage);
      },
      finish: (saved: boolean) => {
        signal.removeEventListener("abort", stopping);
        if (this.active.get(id)?.runId !== runId) return;
        this.active.delete(id);
        if (!saved && !batch) {
          this.results.set(id, {id, runId, batch, stage:signal.aborted ? "stopped" : "failed"});
          if (this.results.size > recentResultLimit) this.results.delete(this.results.keys().next().value!);
        }
        this.changed();
      },
    };
  }

  dismiss({id, runId}: {id:string; runId:string}) {
    if (!runId || this.results.get(id)?.runId !== runId) return;
    this.results.delete(id);
    this.changed();
  }

  startBatch({ids, detail, summaryImages}: BatchRequest, generate: Generate) {
    if (this.batch) throw new Error("前の一括要約の結果を確認してください。");
    if (detail !== undefined) validateSummaryStyle(detail);
    requireMeetingSelection(ids);
    const settings = this.store.preferences.read();
    const driveRevision=this.store.preferences.summaryDriveRevision;
    if (summaryImages !== undefined && summaryImages !== settings.summaryImages) throw new Error("画像の送信設定が変更されました。内容を確認し直してください。");
    const queue = ids.map(id => ({id, base:this.store.documents.current({id, kind:"summary"})}));
    const batch: SummaryBatch = {runId:crypto.randomUUID(), total:ids.length, saved:0, failures:[], status:"running"};
    const controller = new AbortController();
    this.batch = batch;
    this.controller = controller;
    this.changed();
    const run = async () => {
      for (const {id, base} of queue) {
        if (controller.signal.aborted) break;
        try {
          await generate({id, base, operation:"summary", prompt:"", detail}, {batchSignal:controller.signal, driveRevision, settings});
          batch.saved++;
        } catch (error) {
          if (!controller.signal.aborted) batch.failures.push({id, message:String(error)});
        }
        this.changed();
      }
      batch.status = controller.signal.aborted ? "stopped" : "finished";
      this.controller = undefined;
      this.changed();
    };
    void run();
  }

  stopBatch(runId: string) {
    if (runId && this.batch?.runId === runId) this.abort();
  }

  abort() {
    if (!this.controller || !this.batch || this.controller.signal.aborted) return;
    this.batch.status = "stopping";
    this.controller.abort();
    this.changed();
  }

  dismissBatch(runId: string) {
    if (!runId || this.controller || this.batch?.runId !== runId) return;
    this.batch = undefined;
    this.changed();
  }
}
