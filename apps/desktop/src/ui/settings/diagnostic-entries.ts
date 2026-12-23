import type { DisplayLanguage } from "../../contract/appearance";
import type { DiagnosticEntry, DiagnosticEvent } from "../../contract/diagnostics";

const descriptions: Record<DiagnosticEvent, Record<DisplayLanguage, string>> = {
  launch: {ja:"Dahlia を起動", en:"Dahlia launched"},
  starting: {ja:"録音の準備を開始", en:"Preparing to record"},
  recording: {ja:"録音を開始", en:"Recording started"},
  stopping: {ja:"録音を停止中", en:"Stopping recording"},
  transcribing: {ja:"文字起こしを開始", en:"Transcription started"},
  finished: {ja:"音声処理を終了", en:"Audio processing ended"},
  updateAvailable: {ja:"アップデートを検出", en:"Update available"},
  updateReady: {ja:"アップデートの準備完了", en:"Update ready"},
  "issue:start": {ja:"録音を開始できませんでした", en:"Could not start recording"},
  "issue:recording": {ja:"録音の問題", en:"Recording issue"},
  "issue:mic": {ja:"マイク入力の問題", en:"Microphone input issue"},
  "issue:system": {ja:"システム音声の問題", en:"System audio issue"},
  "issue:inputChange": {ja:"入力の切り替えに失敗", en:"Input switch failed"},
  "issue:liveTranscript": {ja:"ライブ文字起こしの問題", en:"Live transcription issue"},
  "issue:captionOverlay": {ja:"字幕の表示に失敗", en:"Could not display captions"},
  "issue:captionChange": {ja:"字幕の変更に失敗", en:"Could not change captions"},
  "issue:automaticCapture": {ja:"自動撮影の問題", en:"Automatic screenshot issue"},
  "issue:conference": {ja:"会議への参加に失敗", en:"Could not join meeting"},
  "issue:transcription": {ja:"文字起こしの問題", en:"Transcription issue"},
  "issue:playback": {ja:"再生の問題", en:"Playback issue"},
  "issue:summary": {ja:"要約生成の問題", en:"Summary issue"},
  "issue:liveCanvas": {ja:"ライブ Canvas の問題", en:"Live Canvas issue"},
  "issue:recordingEvents": {ja:"録音イベントの問題", en:"Recording event issue"},
};

export function localTimestamp(at: number) {
  const local = new Date(at);
  return new Date(at - local.getTimezoneOffset() * 60_000).toISOString().slice(0, 19).replace("T", " ");
}

export function diagnosticRows(entries: DiagnosticEntry[], language: DisplayLanguage) {
  return entries.map(({at, event}) => {
    const time = localTimestamp(at);
    const message = descriptions[event][language];
    return {time, message, issue:event.startsWith("issue:"), text:`${time}  ${message}`};
  });
}

export function filterLog(rows: ReturnType<typeof diagnosticRows>, query: string, issues: boolean) {
  const needle = query.normalize("NFKC").trim().toLowerCase();
  return rows.filter(row => (!issues || row.issue) && row.text.normalize("NFKC").toLowerCase().includes(needle));
}
