import { isWindowTarget, type CaptureTarget, type RecordingJob, type WindowTarget } from "../contract/media";
import type { ScreenshotPreferences } from "../contract/recording-preferences";
import type { Media } from "../platform/media";
import type { MeetingWindowSearch } from "../platform/meeting-links";
import type { MeetingErrors } from "./meeting-errors";

export class AutomaticCapture {
  private controller?: AbortController;
  private search?: AbortController;
  private pending?: WindowTarget;
  private preferWindow = false;
  private revision = 0;

  constructor(
    private job: RecordingJob,
    private settings: ScreenshotPreferences,
    private media: Pick<Media, "watch" | "captureWindows">,
    private errors: MeetingErrors,
    private changed: () => void,
    private save: Parameters<Media["watch"]>[3],
  ) {}

  async windows() {
    const revision = this.revision;
    const windows = await this.media.captureWindows();
    if (revision !== this.revision) return [];
    return windows;
  }

  ready() {
    if (this.pending) this.switchWindow(this.pending);
    else if (!this.preferWindow && this.settings.screenshotInterval) this.start("display");
    else this.changed();
  }

  async follow(find: MeetingWindowSearch) {
    this.preferWindow = true;
    this.begin("selecting");
    const search = this.search = new AbortController();
    let opened = false;
    try {
      await find(search.signal, target => {
        if (this.search !== search || search.signal.aborted) return;
        opened = true;
        this.switchWindow(target);
      });
    } catch {
      if (search.signal.aborted) return;
      if (opened) this.fail("会議ウィンドウを確認できませんでした。撮影対象を手動で選んでください。");
      else {
        this.errors.report(this.job.meeting, "conference", "会議リンクを開けませんでした。録音の状態を確認し、参加し直してください。", this.job.recording);
        this.stop();
      }
      return;
    }
    if (search.signal.aborted) return;
    this.search = undefined;
    if (!this.pending && !this.controller) this.fail("会議ウィンドウを特定できませんでした。撮影対象を手動で選んでください。");
  }

  private switchWindow(target: WindowTarget | null) {
    this.controller?.abort();
    this.controller = undefined;
    this.pending = target ?? undefined;
    if (this.job.phase !== "recording") return;
    this.job.automatic!.target = target ? "window" : "selecting";
    if (target) {
      this.pending = undefined;
      this.observe(target);
    } else delete this.job.automatic!.window;
    this.changed();
  }

  private begin(target: NonNullable<RecordingJob["automatic"]>["target"]) {
    this.revision++;
    this.errors.clear(this.job.meeting, "automaticCapture");
    this.job.automatic = {id: crypto.randomUUID(), target};
  }

  start(target: CaptureTarget, expected?: string) {
    if (this.job.automatic?.id !== expected) throw new Error("撮影対象が変わりました。もう一度選んでください。");
    if (target !== "display" && !isWindowTarget(target)) throw new Error("撮影するウィンドウを指定してください。");
    if (this.job.automatic) this.cancel();
    this.begin(target === "display" ? "display" : "window");
    this.observe(target);
    this.changed();
  }

  private observe(target: CaptureTarget) {
    if (target !== "display") this.job.automatic!.window = {id:target.id, pid:target.pid};
    this.controller = new AbortController();
    void this.watch(target, this.controller.signal);
  }

  private async watch(target: CaptureTarget, signal: AbortSignal) {
    try {
      await this.media.watch(this.settings, target, signal, frame => {
        if (signal.aborted || this.job.phase !== "recording") return;
        try { this.save(frame); }
        catch { this.fail("画像を保存できなかったため、自動撮影を停止しました。"); }
      });
    } catch {}
    if (signal.aborted) return;
    if (this.search) this.switchWindow(null);
    else this.fail("自動撮影を停止しました。撮影対象と画面収録のアクセス権を確認してください。");
  }

  private fail(message: string) {
    this.errors.report(this.job.meeting, "automaticCapture", message, this.job.recording);
    this.stop();
  }

  private cancel() {
    this.search?.abort();
    this.search = undefined;
    this.pending = undefined;
    this.controller?.abort();
    this.controller = undefined;
  }

  stop() {
    this.revision++;
    if (!this.job.automatic) return;
    this.cancel();
    this.job.automatic = undefined;
    this.changed();
  }
}
