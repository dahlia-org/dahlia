import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { PendingRecording, TranscriptionFailure } from "../contract/media";
import type { TranscriptionPreferences } from "../contract/recording-preferences";
import { validateDetection } from "../contract/recognition";
import type { AudioRetention } from "./retention";

type FailureRow = Omit<TranscriptionFailure, "languageDetection"> & {detection: string};
type AttemptRow = Omit<PendingRecording, "failure"> & (
  FailureRow | {attempt: null; status: null; locale: null; stallMinutes: null; detection: null}
);

const visibleRecordings = `SELECT m.id,m.title,r.id recording,coalesce(r.started,r.created) created,
  a.attempt,a.status,a.locale,a.stall_minutes stallMinutes,a.language_detection detection FROM recordings r
  LEFT JOIN transcription_attempts a ON a.recording=r.id
  JOIN meetings m ON m.id=r.meeting LEFT JOIN meeting_info i ON i.meeting=m.id
  WHERE m.workspace=? AND coalesce(i.trashed,0)=0 AND EXISTS(SELECT 1 FROM audio_segments WHERE recording=r.id)`;

function decodeFailure({attempt, status, locale, stallMinutes, detection}: FailureRow): TranscriptionFailure {
  const saved = JSON.parse(detection);
  // Earlier attempts wrapped the selected candidates when requesting fresh detection.
  const languageDetection = validateDetection(saved?.redetect === true ? saved.candidates : saved);
  return {attempt, status, locale, stallMinutes, languageDetection};
}

function pendingRecording(row: AttemptRow): PendingRecording {
  const {id, title, recording, created} = row;
  return {id, title, recording, created, failure: row.attempt === null ? undefined : decodeFailure(row)};
}

export class TranscriptionAttempts {
  constructor(private db: Database, private workspace: string, private retention: AudioRetention) {
    db.run("UPDATE transcription_attempts SET status='interrupted' WHERE status='running'");
  }

  start(recording: string, {locale, stallMinutes, languageDetection}: TranscriptionPreferences) {
    this.db.transaction(() => {
      this.retention.retry(recording);
      this.db.run<[string,string,string,number,string]>(`INSERT OR REPLACE INTO transcription_attempts(recording,attempt,status,locale,stall_minutes,language_detection)
        VALUES(?,?,'running',?,?,?)`, [recording, crypto.randomUUID(), locale, stallMinutes, JSON.stringify(languageDetection)]);
    })();
  }

  fail(recording: string, status: TranscriptionFailure["status"]) {
    this.db.run<[string,InputId<"recording">]>("UPDATE transcription_attempts SET status=? WHERE recording=? AND status='running'", [status, recording]);
  }

  complete(recording: string) {
    this.db.run<[InputId<"recording">]>("DELETE FROM transcription_attempts WHERE recording=?", [recording]);
  }

  failure(recording: string) {
    const row = this.db.query<FailureRow, [InputId<"recording">]>(`SELECT attempt,status,locale,stall_minutes AS stallMinutes,language_detection detection
      FROM transcription_attempts WHERE recording=? AND status<>'running'`).get(recording);
    return row ? decodeFailure(row) : undefined;
  }

  dismiss(attempt: string) {
    const saved = this.db.run<[string,string]>(`UPDATE transcription_attempts SET dismissed=1 WHERE attempt=? AND status<>'running'
      AND recording IN (SELECT r.id FROM recordings r JOIN meetings m ON m.id=r.meeting WHERE m.workspace=?)`, [attempt, this.workspace]);
    if (!saved.changes) throw new Error("文字起こしの状態が変わりました。もう一度確認してください。");
  }

  notice(): PendingRecording | undefined {
    const row = this.db.query<AttemptRow, [string]>(`${visibleRecordings}
      AND a.status<>'running' AND a.dismissed=0 ORDER BY a.rowid DESC LIMIT 1`).get(this.workspace);
    return row ? pendingRecording(row) : undefined;
  }

  pending(offset: number) {
    if (!Number.isSafeInteger(offset) || offset < 0) throw new Error("表示位置が不正です。");
    const rows = this.db.query<AttemptRow, [string,number]>(`${visibleRecordings}
      AND (a.status<>'running' OR (a.recording IS NULL AND NOT EXISTS(
        SELECT 1 FROM transcripts t JOIN transcript_revisions v ON v.transcript=t.id
        LEFT JOIN live_revisions l ON l.revision=v.id WHERE t.recording=r.id AND l.revision IS NULL)))
      ORDER BY created DESC,r.rowid DESC LIMIT 11 OFFSET ?`).all(this.workspace, offset);
    const items = rows.slice(0, 10).map(pendingRecording);
    return {items, more: rows.length > items.length};
  }
}
