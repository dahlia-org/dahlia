import type { AudioInput, InputSelection, RecordingControls, RecordingJob } from "../contract/media";
import { validMicrophone } from "../contract/recording-preferences";
import type { InputChange } from "../platform/audio-capture";

type Selection = RecordingControls["changeInput"]["params"];
type Recovery = NonNullable<RecordingJob["recovery"]>;

export class RecordingInputs {
  private readonly active = new Set<AudioInput>();
  private recovery?: Recovery;
  private resume?: (source:AudioInput)=>Promise<void>;
  private send?: (input:InputChange)=>Promise<void>;
  private pending?: InputChange;
  private microphone = "";
  interrupted = false;
  addedSource = false;

  constructor(
    private job:RecordingJob,
    private changed:(applied?:InputSelection)=>void,
    private warn:(source:AudioInput | "inputChange",message:string)=>void,
    private resetPreview:(source:AudioInput)=>void,
  ) {
    if (job.source === "both" || job.source === "mic") this.active.add("mic");
    if (job.source === "both" || job.source === "system") this.active.add("system");
  }

  ready(microphone:string, resume?: (source:AudioInput)=>Promise<void>, send?: (input:InputChange)=>Promise<void>) {
    this.microphone = microphone;
    this.resume = resume;
    this.send = send;
    this.sync();
  }

  private sync() {
    this.job.source = this.active.size === 2 ? "both" : this.active.values().next().value;
    this.job.recovery = this.resume && this.job.source ? this.recovery : undefined;
    this.job.inputs = this.send && this.job.source ? {
      revision:crypto.randomUUID(), microphone:this.microphone, pending:this.pending?.source,
    } : undefined;
  }

  async change({expected, source, enabled, microphone}:Selection) {
    const invalid = new Error("録音元の状態が変わりました。");
    if (this.job.phase !== "recording" || !this.send || !this.job.inputs || this.job.inputs.revision !== expected ||
        this.pending || this.recovery?.pending || (source !== "mic" && source !== "system") || typeof enabled !== "boolean") throw invalid;
    const selectingMic = source === "mic" && enabled;
    if (selectingMic ? !validMicrophone(microphone) : microphone !== undefined) throw invalid;
    if (enabled && this.active.has(source) && (!selectingMic || microphone === this.microphone)) throw invalid;
    if (!enabled && (!this.active.has(source) || this.active.size < 2)) throw invalid;
    const change = this.pending = {revision:crypto.randomUUID(), source, enabled, microphone};
    this.sync();
    this.changed();
    try { await this.send(change); }
    catch (error) {
      if (this.pending === change) {
        this.pending = undefined;
        this.sync();
        this.changed();
      }
      throw error;
    }
  }

  acknowledged = (source:AudioInput, revision:string, applied:boolean) => {
    const change = this.pending;
    if (!change || change.source !== source || change.revision !== revision || this.job.phase !== "recording") return;
    this.pending = undefined;
    if (!applied) {
      this.sync();
      this.warn("inputChange", "録音元を変更できませんでした。機器の接続と録音状態を確認してください。");
      return;
    }
    this.resetPreview(source);
    if (change.enabled) {
      if (!this.active.has(source)) this.addedSource = true;
      this.active.add(source);
      if (change.microphone !== undefined) this.microphone = change.microphone;
      if (this.recovery?.source === source) this.restore();
    } else this.active.delete(source);
    this.sync();
    this.changed(change);
  };

  async resumeInput(id:string) {
    const current = this.job.recovery;
    if (this.job.phase !== "recording" || !current || current.id !== id || current.pending || this.pending || !this.resume) {
      throw new Error("録音元の状態が変わりました。");
    }
    current.pending = true;
    this.sync();
    this.changed();
    try { await this.resume(current.source); }
    catch (error) {
      if (this.job.recovery === current) {
        current.pending = false;
        this.changed();
      }
      throw error;
    }
  }

  private restore() {
    this.recovery = undefined;
    this.job.inputGap = true;
  }

  resumed = (source:AudioInput) => {
    if (!this.resume || this.job.phase !== "recording" || !this.recovery?.pending || this.recovery.source !== source) return;
    this.active.add(source);
    this.restore();
    this.sync();
    this.changed({source,enabled:true});
  };

  failed = (source:AudioInput, message:string) => {
    if (!this.active.has(source) && this.pending?.source !== source && this.recovery?.source !== source) return;
    if (this.pending?.source === source) this.pending = undefined;
    this.interrupted = true;
    this.active.delete(source);
    this.recovery = {source, id:crypto.randomUUID(), pending:false};
    this.resetPreview(source);
    this.sync();
    this.warn(source, `${source === "mic" ? "マイク" : "Mac の音声"}：${message}`);
  };

  stop() {
    this.resume = undefined;
    this.send = undefined;
    this.pending = undefined;
    this.job.recovery = undefined;
    this.job.inputs = undefined;
  }
}
