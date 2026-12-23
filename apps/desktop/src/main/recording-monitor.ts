import type { AudioInput, AudioLevels, RecordingJob } from "../contract/media";
import type { RecordingPreferences } from "../contract/recording-preferences";
import type { CaptureCommands } from "../platform/audio-capture";
import type { CaptionDisplay } from "../platform/floating-captions";
import type { LiveTranscript } from "../storage/live-transcript";
import { RecordingCaptions } from "./recording-captions";
import { RecordingInputs } from "./recording-inputs";

export class RecordingMonitor {
  readonly captions: RecordingCaptions;
  readonly inputs: RecordingInputs;
  private readonly levels = new Map<AudioInput, {value:number; at:number}>();
  private speechFailed = false;
  private timer?: ReturnType<typeof setInterval>;

  constructor(
    private job: RecordingJob,
    private transcript: LiveTranscript,
    private warn: (source: AudioInput | "liveTranscript" | "captionOverlay" | "captionChange" | "inputChange", message: string) => void,
    changed: (restored?:AudioInput | "captionOverlay" | "captionChange")=>void,
    display?: CaptionDisplay,
  ) {
    this.captions = new RecordingCaptions(job, display, changed, warn);
    this.inputs = new RecordingInputs(job, restored => {
      this.captions.syncSource();
      changed(restored);
    }, (source,message) => {
      this.captions.syncSource();
      warn(source,message);
    }, source => {
      this.levels.delete(source);
      this.captions.clear(source);
    });
  }

  ready(settings: RecordingPreferences, directory: string, commands:CaptureCommands = {}, locales?:string[]) {
    this.inputs.ready(settings.microphone,commands.resume,commands.changeInput);
    this.captions.ready(settings,commands.changeCaptions,locales);
    if (settings.liveDraft) {
      const read = this.transcript.follow(this.job.recording, directory);
      this.timer = setInterval(() => {
        try { if (read()) return; } catch {}
        clearInterval(this.timer);
        this.speechWarning("ライブ初版の取り込みが停止しました。録音停止時に保存を再試行します。");
      }, 250);
    }
  }

  level = (track:AudioInput, value:number) => {
    if (this.job.phase!=="recording" || (this.job.source!=="both" && this.job.source!==track)) return;
    this.levels.set(track,{value,at:performance.now()});
  };

  inputLevels() {
    const result:AudioLevels={};
    const cutoff=performance.now()-500;
    for (const [track, sample] of this.levels) {
      if (sample.at>=cutoff) result[track]=sample.value;
    }
    return result;
  }

  stopInputs() {
    this.captions.stop();
    this.levels.clear();
    this.inputs.stop();
  }

  stop() {
    this.stopInputs();
    clearInterval(this.timer);
  }

  speechWarning = (event: string) => {
    if (this.speechFailed) return;
    this.speechFailed = true;
    this.warn("liveTranscript", event);
  };
}
