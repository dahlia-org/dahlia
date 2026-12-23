import type { RecordingJob } from "../contract/media";
import type { RecordingStore, TranscriptionInput } from "../storage/recordings";
import { SpeechStalled, type Media } from "../platform/media";
import type { MeetingErrors } from "./meeting-errors";
import type { RecordingPreferences, TranscriptionPreferences } from "../contract/recording-preferences";
import { detectionCandidates, fallbackLocales, recognitionLocales } from "../contract/recognition";
import type { SpeechDirectory } from "./speech-directory";
import type { SummaryAutomation } from "../contract/ai-preferences";

export type SessionSettings = RecordingPreferences & TranscriptionPreferences & SummaryAutomation;
type Services = {errors:MeetingErrors; transcribed?:(id:string, settings:SummaryAutomation)=>void};

export function transcriptionSettings(recordings:Pick<RecordingStore,"transcriptions">, settings:SessionSettings, speech:SpeechDirectory|undefined,
  recording:string, locale?:string, summarize=false, retryAttempt?:string) {
  const retry = {...settings, autoSummary:summarize === true};
  if (retryAttempt !== undefined) {
    const failure = recordings.transcriptions.failure(recording);
    if (!failure || failure.attempt !== retryAttempt || locale !== undefined) throw new Error("文字起こしの状態が変わりました。もう一度確認してください。");
    retry.locale = failure.locale;
    retry.languageDetection = failure.languageDetection;
    retry.stallMinutes = failure.stallMinutes;
  } else if (locale === "auto") {
    retry.languageDetection = detectionCandidates(settings.recognition);
  } else if (locale !== undefined) {
    const locales = recognitionLocales(speech?.locales ?? fallbackLocales,settings.recognition,settings.locale);
    if (!locales.includes(locale)) throw new Error("認識言語を選択してください。");
    retry.locale = locale;
    retry.languageDetection = "off";
  }
  return retry;
}

export async function transcribeRecording(recordings:Pick<RecordingStore,"transcriptions"|"saveTranscript">,media:Pick<Media,"transcribe">,services:Services,
  job:RecordingJob,input:TranscriptionInput,settings:SessionSettings,signal:AbortSignal,closing:()=>boolean) {
  try {
    let fallbacks = 0;
    const lines = await media.transcribe(input.directory, signal, settings.locale, settings.stallMinutes,
      settings.languageDetection, count => { fallbacks = count; });
    signal.throwIfAborted();
    recordings.saveTranscript(input, lines);
    if (fallbacks) services.errors.report(job.meeting, "transcription", `言語を判定できなかった ${fallbacks} 区間は候補内の優先言語で文字起こししました。`);
    else services.errors.clear(job.meeting, "transcription");
  } catch (error) {
    const status = closing() ? "interrupted" : signal.aborted ? "cancelled" : error instanceof SpeechStalled ? "stalled" : "failed";
    recordings.transcriptions.fail(job.recording, status);
    if (status === "failed") throw error;
    return;
  }
  if (settings.autoSummary) services.transcribed?.(job.meeting, settings);
}
