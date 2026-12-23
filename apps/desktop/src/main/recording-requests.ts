import type { Handlers } from "../contract/request";
import type { MicrophoneRequests, RecordingControls, RecordingRequests, RecordingSetupRequests } from "../contract/media";
import { recordingChoices, recordingSetup, requireRecordingSetup } from "../contract/recording-preferences";
import type { Preferences } from "../contract/preferences";
import { fallbackLocales, recognitionLocales } from "../contract/recognition";
import type { SpeechDirectory } from "./speech-directory";
import type { PreferenceStore } from "../storage/preferences";
import type { Store } from "../storage/store";
import type { Meetings } from "./meetings";

export function recordingSetupRequests(
  meetings: Pick<Meetings,"requireRecordable">,
  preferences: PreferenceStore,
  microphones: Handlers<MicrophoneRequests>,
  changed: () => void,
  speech?:SpeechDirectory,
): Handlers<RecordingSetupRequests> {
  function panelSetup(settings:Preferences) {
    const captionLocales = recognitionLocales(speech?.locales ?? fallbackLocales,settings.recognition,settings.subtitleLocale || settings.locale);
    const {imageProvider:provider,imageModel:model}=settings;
    return {...recordingSetup(settings),captionLocales,...(provider && model ? {canvasDestination:{provider,model}} : {})};
  }
  return {
    ...microphones,
    recordingSetup: () => panelSetup(preferences.read()),
    configureRecording: ({expected,choices,canvas}) => {
      meetings.requireRecordable();
      const {next}=preferences.edit(current=>{
        requireRecordingSetup(current,expected);
        const next = {...current,...recordingChoices(choices)};
        if (canvas) {
          if (canvas.enabled!==false && (canvas.enabled!==true || !current.imageModel || !current.imageProvider ||
              canvas.confirmed?.provider!==current.imageProvider || canvas.confirmed?.model!==current.imageModel)) {
            throw new Error("録音設定が変わりました。内容を確認してから再度お試しください。");
          }
          next.liveCanvas=canvas.enabled;
        }
        if (next.subtitleLocale && next.subtitleLocale!==current.subtitleLocale && !panelSetup(current).captionLocales.includes(next.subtitleLocale)) {
          throw new Error("字幕の設定を確認してください。");
        }
        return {next,agents:[],result:undefined};
      });
      changed();
      return panelSetup(next);
    },
  };
}

export function recordingControls(meetings: Meetings): Handlers<RecordingControls> {
  return {
    setCaptionOverlay: input => meetings.setCaptionOverlay(input),
    changeCaptions: input => meetings.changeCaptions(input),
    changeInput: input => meetings.changeInput(input),
    resumeInput: ({recording,interruption}) => meetings.resumeInput(recording,interruption),
    stop: ({recording}) => meetings.stop(recording),
    cancel: ({recording}) => meetings.cancel(recording),
    captureWindows: ({recording}) => meetings.captureWindows(recording),
    startAutomatic: ({recording, target, expected}) => meetings.startAutomatic(recording, target, expected),
    stopAutomatic: ({recording, capture}) => meetings.stopAutomatic(recording, capture),
    captions: ({recording}) => meetings.captions(recording),
    inputLevels: ({recording}) => meetings.inputLevels(recording),
    liveCanvas: ({recording, enabled}) => meetings.liveCanvas(recording, enabled),
  };
}

export function recordingRequests(meetings: Meetings, store: Pick<Store,"lines"|"locateLine"|"preferences"|"recordings">, pendingChanged?: () => void): Handlers<RecordingRequests> {
  return {
    ...recordingControls(meetings),
    record: ({id,expected}) => {
      if (expected!==undefined) requireRecordingSetup(store.preferences.read(),expected);
      meetings.record(id);
    },
    confirmedHead: ({recording}) => meetings.confirmedHead(recording),
    confirmed: ({recording,cursor}) => meetings.confirmedLines(recording,cursor),
    play: ({id, recording, offset}) => meetings.play(id, recording, offset),
    stopPlayback: () => meetings.stopPlayback(),
    transcribe: ({id, recording, locale, summarize, retryAttempt}) => meetings.transcribe(id, recording, locale, summarize, retryAttempt),
    pendingRecordings: ({offset}) => store.recordings.transcriptions.pending(offset),
    dismissTranscription: ({attempt}) => { store.recordings.transcriptions.dismiss(attempt); pendingChanged?.(); },
    lines: ({id, revision, cursor}) => store.lines(id, revision, cursor),
    locateLine: ({id, query}) => store.locateLine(id, query),
  };
}
