import type { AudioInput, CaptionText, InputSelection, RecordingControls, RecordingJob } from "../contract/media";
import type { RecordingPreferences } from "../contract/recording-preferences";
import { fallbackLocales, captionLocales } from "../contract/recognition";
import type { CaptionChange, CaptureCommands } from "../platform/audio-capture";
import type { CaptionDisplay, CaptionLine, CaptionPreview } from "../platform/floating-captions";

export class RecordingCaptions {
  private preview: CaptionPreview = {};
  private overlay?: AbortController;
  private preferredSource?: RecordingJob["source"];
  private selectedInputs?: RecordingJob["source"];
  private send?: CaptureCommands["changeCaptions"];
  private pending?: CaptionChange;
  private revision = "";
  private locales:string[] = [];

  constructor(
    private job: RecordingJob,
    private display: CaptionDisplay | undefined,
    private changed: (restored?: "captionOverlay" | "captionChange") => void,
    private warn: (source: "captionOverlay" | "captionChange", message: string) => void,
  ) {}

  ready(settings:RecordingPreferences, send?:CaptureCommands["changeCaptions"], locales=fallbackLocales) {
    this.preferredSource = settings.subtitleSource;
    this.selectedInputs = settings.source;
    this.locales = captionLocales(locales,settings);
    this.send = send;
    this.job.resumeCaptionLocale = settings.subtitleLocale || settings.locale;
    this.job.captionLocale = settings.live ? this.job.resumeCaptionLocale : undefined;
    this.syncControl();
    this.syncSource(true);
  }

  private syncControl() {
    this.job.captionControl = this.send ? {revision:crypto.randomUUID(),pending:!!this.pending,locales:this.locales} : undefined;
  }

  async change({recording,expected,locale,resumeOnly}:RecordingControls["changeCaptions"]["params"]) {
    if (this.job.phase !== "recording" || this.job.recording !== recording || !this.send || this.pending ||
        !this.job.captionControl || this.job.captionControl.revision !== expected ||
        (resumeOnly && (this.job.captionLocale || !locale)) ||
        (locale !== null && !this.locales.includes(locale)) || (this.job.captionLocale ?? null) === locale) {
      throw new Error("字幕の状態が変わりました。もう一度お試しください。");
    }
    if (resumeOnly && locale) {
      this.job.resumeCaptionLocale = locale;
      this.syncControl();
      this.changed("captionChange");
      return;
    }
    const change = this.pending = {
      revision:crypto.randomUUID(), subtitleLocale:locale ?? "", subtitleSource:locale ? this.preferredSource : undefined,
    };
    this.syncControl();
    this.changed();
    try { await this.send(change); }
    catch (error) {
      if (this.pending === change) {
        this.pending = undefined;
        this.syncControl();
        this.changed();
      }
      throw error;
    }
  }

  acknowledged = (revision:string, applied:boolean) => {
    const change = this.pending;
    if (!change || change.revision !== revision || this.job.phase !== "recording") return;
    this.pending = undefined;
    this.syncControl();
    if (!applied) {
      this.warn("captionChange", "字幕言語を変更できませんでした。Mac で利用できる言語を選んでください。録音は続いています。");
      return;
    }
    this.preview = {};
    this.revision = revision;
    const enabling = !this.job.captionLocale && !!change.subtitleLocale;
    this.job.captionLocale = change.subtitleLocale || undefined;
    if (change.subtitleLocale) this.job.resumeCaptionLocale = change.subtitleLocale;
    this.syncSource(enabling);
    this.changed("captionChange");
  };

  stop() {
    this.pending = undefined;
    this.send = undefined;
    this.job.captionLocale = undefined;
    this.syncControl();
    this.syncSource();
  }

  syncSource(show = false, applied?: InputSelection) {
    // A lost device doesn't change the user's choice of recording inputs.
    if (applied) {
      if (!applied.enabled) this.selectedInputs = applied.source === "mic" ? "system" : "mic";
      else if (this.selectedInputs !== applied.source) this.selectedInputs = "both";
    }
    let source = this.job.captionLocale ? this.job.source : undefined;
    if (this.selectedInputs === "both" && this.preferredSource !== "both" && source !== this.preferredSource) {
      source = source === "both" ? this.preferredSource : undefined;
    }
    this.job.live = source;
    if (source !== "both" && source !== "mic") delete this.preview.mic;
    if (source !== "both" && source !== "system") delete this.preview.system;
    if (!source) this.hide();
    else if (show && this.display) this.setOverlay({action:"show", recording:this.job.recording});
  }

  clear(track:AudioInput) { delete this.preview[track]; }

  receive = (track: AudioInput, lines: readonly CaptionLine[], revision: string) => {
    if (revision !== this.revision || (this.job.live !== "both" && this.job.live !== track)) return;
    if (lines.length) this.preview[track] = lines;
    else delete this.preview[track];
  };

  lines() {
    const result: CaptionText = {};
    for (const track of ["mic", "system"] as const) {
      const lines = this.preview[track];
      if (!lines) continue;
      result[track] = lines.map(line => line.translation ? `${line.text}\n${line.translation}` : line.text).join("\n");
      if (lines.some(line => line.translationFailed)) result.translationUnavailable = true;
    }
    return result;
  }

  setOverlay(input: RecordingControls["setCaptionOverlay"]["params"]) {
    if (this.job.phase !== "recording" || this.job.recording !== input.recording || !this.job.live || !this.display) {
      throw new Error("ライブ字幕は現在利用できません。");
    }
    if (input.action === "hide") {
      if (this.job.captionOverlay && input.overlay === this.job.captionOverlay.id) {
        this.hide();
        this.changed();
      }
      return;
    }
    if (input.action !== "show" || this.overlay) return;
    const controller = this.overlay = new AbortController();
    this.job.captionOverlay = {id: crypto.randomUUID(), ready: false};
    this.changed("captionOverlay");
    void this.run(this.display, controller);
  }

  private async run(display: CaptionDisplay, controller: AbortController) {
    const {signal} = controller;
    try {
      await display(() => signal.aborted ? {} : {...this.preview}, () => {
        if (signal.aborted || !this.job.captionOverlay) return;
        this.job.captionOverlay.ready = true;
        this.changed();
      }, signal);
    } catch {
      if (!signal.aborted) this.warn("captionOverlay", "字幕ウィンドウを開けませんでした。録音は続いています。");
    } finally {
      if (this.overlay === controller) {
        this.hide();
        this.changed();
      }
    }
  }

  private hide() {
    this.overlay?.abort();
    this.overlay = undefined;
    this.job.captionOverlay = undefined;
  }
}
