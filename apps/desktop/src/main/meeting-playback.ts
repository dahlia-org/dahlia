import type { RecordingActivity } from "../contract/library";
import type { Media } from "../platform/media";
import type { RecordingStore } from "../storage/recordings";
import type { MeetingErrors } from "./meeting-errors";

export class MeetingPlayback {
  private active?:{state:NonNullable<RecordingActivity["playback"]>;controller:AbortController};

  constructor(private recordings:Pick<RecordingStore,"audioDirectory">, private media:Pick<Media,"play">,
    private errors:MeetingErrors, private changed:(id:string)=>void) {}

  get state() { return this.active?.state; }

  play(id:string, recording:string, offset:number) {
    const directory = this.recordings.audioDirectory(id,recording);
    this.stop();
    const controller = new AbortController();
    this.active = {controller,state:{id,recording,offset,started:Date.now()}};
    this.changed(id);
    void this.playAudio(id,directory,offset,controller);
  }

  private async playAudio(id:string, directory:string, offset:number, controller:AbortController) {
    try { await this.media.play(directory,offset,controller.signal); }
    catch (error) {
      if (!controller.signal.aborted) this.errors.report(id,"playback",String(error));
    } finally {
      if (this.active?.controller === controller) {
        this.active = undefined;
        this.changed(id);
      }
    }
  }

  stop() { this.active?.controller.abort(); }
}
