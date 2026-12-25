import { screenshotEncoding } from "../contract/recording-preferences";
import type { Store } from "../storage/store";
import type { Media } from "../platform/media";
import type { MeetingDrafts } from "./meeting-drafts";

export class ManualCapture {
  private pending?:{controller:AbortController; task:Promise<void>};

  constructor(private store:Pick<Store,"requireMeeting"|"saveCapture"|"library"|"preferences">,private media:Pick<Media,"screenshot">,
    private drafts:Pick<MeetingDrafts,"find"|"saved">,private changed:(id:string,kind:"meeting"|"content")=>void,
    private imageConnection?:()=>string|undefined) {}

  get busy() { return !!this.pending; }

  shutdown() {
    this.pending?.controller.abort();
    return this.pending?.task;
  }

  async capture(id:string, closing:boolean) {
    const draft = this.drafts.find(id);
    if (!draft) this.store.requireMeeting(id);
    if (closing || this.pending) throw new Error("撮影中または終了処理中です。");
    const controller = new AbortController();
    const encoding = screenshotEncoding(this.store.preferences.read());
    const task = this.media.screenshot(controller.signal,encoding).then(frame => {
      this.store.saveCapture(id,frame,this.imageConnection?.(),draft);
      if (draft) this.drafts.saved(draft);
      this.changed(id, draft ? "meeting" : "content");
    }).finally(() => {
      this.store.library.holdCapture();
      this.pending = undefined;
    });
    this.store.library.holdCapture(draft);
    this.pending = {controller,task};
    return task;
  }
}
