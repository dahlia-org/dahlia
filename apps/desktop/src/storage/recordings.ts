import { storageId, type InputId, type MeetingId, type RecordingId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { existsSync, readFileSync, unlinkSync } from "node:fs";
import { join } from "node:path";
import type { Recording, TranscriptRevision, Utterance } from "../contract/media";
import type { TranscriptionPreferences } from "../contract/recording-preferences";
import type { LiveTranscript } from "./live-transcript";
import { AudioRetention, type AudioSnapshot } from "./retention";
import { appendTranscriptRevision } from "./transcript-revisions";
import { segmentFiles } from "./segments";
import { SpeechJournal } from "./speech-journal";
import { TranscriptionAttempts } from "./transcription-attempts";
import type { RecordingDeliveries } from "./recording-deliveries";

type FinishOptions = {expectJournal?:boolean; addedSource?:boolean; autoTranscribe?:boolean; beforeFinalizeLive?:()=>void};
export type TranscriptionInput = Readonly<{directory:string; recording:InputId<"recording">; audio:AudioSnapshot}>;

export class RecordingStore {
  readonly retention: AudioRetention;
  readonly transcriptions: TranscriptionAttempts;
  private pending = new Set<string>();

  constructor(private db:Database,private root:string,private workspace:string,private live:LiveTranscript,
    private deliveries:Pick<RecordingDeliveries,"capture">) {
    this.retention = new AudioRetention(db, root);
    this.transcriptions = new TranscriptionAttempts(db, workspace, this.retention);
    const pending = this.db.query<{id:string}, []>(`SELECT id FROM recordings WHERE status='recording'
      OR (status='legacy' AND NOT EXISTS(SELECT 1 FROM audio_segments WHERE recording=recordings.id))`).all();
    for (const { id } of pending) {
      try { this.finish(id, "interrupted"); } catch { this.pending.add(id); }
    }
  }

  forMeeting(meeting: MeetingId) {
    const recordings: Recording[] = [];
    const rows = this.db.query<{recording:RecordingId; created:number; status:string}, [MeetingId]>(`
      SELECT id AS recording, coalesce(started,created) AS created, status
      FROM recordings WHERE meeting=? ORDER BY created,rowid`).all(meeting);
    for (const {recording,created,status} of rows) {
      const revisions = this.db.query<TranscriptRevision, [InputId<"recording">]>(`
        SELECT r.id,r.created,row_number() OVER (ORDER BY r.rowid) AS number,
          EXISTS(SELECT 1 FROM live_revisions WHERE revision=r.id) live FROM transcript_revisions r JOIN transcripts t ON t.id=r.transcript
        WHERE t.recording=? ORDER BY (r.id=t.current_revision) DESC,r.rowid DESC`).all(recording);
      const audio = this.audioStatus(recording);
      if (audio.audio || revisions.length || status === "recording") {
        const failure = this.transcriptions.failure(recording);
        recordings.push({id:recording, created, interrupted:status === "interrupted", ...audio, revisions, failure});
      }
    }
    return recordings;
  }

  started(id: InputId<"recording">, time: number) {
    const recording = storageId("recording",id);
    return this.db.transaction(()=>{
      const updated=this.db.run<[number,RecordingId]>(
        "UPDATE recordings SET started=? WHERE id=? AND started IS NULL AND status='recording'",[time,recording]);
      return !updated.changes || this.deliveries.capture(recording,"started",time);
    })();
  }

  stopped(recording: InputId<"recording">, time: number) {
    this.db.run<[number,RecordingId]>("UPDATE recordings SET ended=? WHERE id=? AND ended IS NULL AND status='recording'",
      [time,storageId("recording",recording)]);
  }

  nativeEnd(recording: string) {
    const file = join(this.root,recording,"capture.end");
    if (!existsSync(file)) return null;
    const time = Number(readFileSync(file,"utf8"));
    return Number.isSafeInteger(time) && time > 0 ? time : null;
  }

  finish(id: InputId<"recording">, status: "finished" | "interrupted", options: FinishOptions = {}) {
    const recording = storageId("recording",id);
    const {expectJournal, addedSource, autoTranscribe} = options;
    this.pending.add(recording);
    const dir = join(this.root, recording);
    const {files,stems} = segmentFiles(dir);
    const journal = files.has("speech.ndjson") ? new SpeechJournal(dir) : undefined;
    let complete = !expectJournal;
    const segments = Array.from(stems, stem => {
      const [source, number] = stem.split("-");
      const start = stem + ".start";
      const seconds = files.has(start) ? Number(readFileSync(join(dir,start), "utf8")) : NaN;
      return {filename:stem+".caf", source:source!, ordinal:Number(number ?? 0), seconds};
    });
    const origin = Math.min(...segments.map(s => s.seconds).filter(Number.isFinite));
    const eventsSaved=this.db.transaction(() => {
      for (const s of segments) {
        this.db.run<[string,string,string,number,string,number|null]>("INSERT INTO audio_segments VALUES (?,?,?,?,?,?)", [
          crypto.randomUUID(), recording, s.source, s.ordinal, s.filename,
          Number.isFinite(s.seconds) ? Math.round((s.seconds - origin) * 1000) : null,
        ]);
      }
      if (journal) complete = this.live.reconcile(recording, journal);
      const row=this.recordingState(recording);
      if (row.source !== "both" && (addedSource || segments.some(segment => segment.source !== row.source))) {
        row.source = "both";
        this.db.run<[string]>("UPDATE recordings SET source='both' WHERE id=?",[recording]);
      }
      const hasTrack=(track:string)=>segments.some(segment=>segment.source===track && files.has(segment.filename));
      const missingTrack=row.started!==null && ((row.source!=="mic" && !hasTrack("system")) || (row.source!=="system" && !hasTrack("mic")));
      if (!complete || missingTrack) status = "interrupted";
      // The last words may arrive during drain. Snapshot them before finalize removes the live rows.
      options.beforeFinalizeLive?.();
      this.live.finalize(recording);
      const end = this.nativeEnd(recording) ?? (status === "finished" ? Date.now() : null);
      if (end !== null) {
        this.db.run<[number|null,string,number]>("UPDATE recordings SET ended=? WHERE id=? AND (ended IS NULL OR ended>?)", [end,recording,end]);
      }
      const updated=this.db.run<[typeof status,RecordingId]>("UPDATE recordings SET status=? WHERE id=? AND status='recording'",[status,recording]);
      // Capture may finish between the screenshot query and the helper publishing its cutoff.
      this.db.run<[InputId<"recording">,string]>(`UPDATE screenshots SET recording=NULL, offset_ms=NULL WHERE recording=?
        AND created >= (SELECT ended FROM recordings WHERE id=?)`, [recording,recording]);
      return !updated.changes || status!=="finished" || row.started===null || this.deliveries.capture(recording,"finished",Date.now(),autoTranscribe);
    })();
    this.pending.delete(recording);
    if (journal && complete) {
      try { unlinkSync(journal.path); } catch { console.warn("Saved speech journal could not be removed"); }
    }
    return {status,liveComplete:complete,eventsSaved};
  }

  private audioStatus(recording: RecordingId): Pick<Recording,"audio"|"missingTrack"|"audioProblem"> {
    if (this.pending.has(recording)) return {audio:true, audioProblem:"音声の整理が未完了です。録音先を確認して再試行してください。"};
    try { return this.inspectAudio(recording); }
    catch { return {audio:true, audioProblem:"録音先を読み取れません。アクセス権を確認してください。"}; }
  }

  private recordingState(recording: RecordingId) {
    return this.db.query<{started:number|null; source:"both"|"mic"|"system"}, [RecordingId]>(
      "SELECT started,source FROM recordings WHERE id=? LIMIT 1").get(recording)!;
  }

  private inspectAudio(recording: RecordingId) {
    const dir = join(this.root, recording);
    const segments = this.db.query<{filename:string; source:"mic"|"system"; ordinal:number}, [RecordingId]>(
      "SELECT filename,source,ordinal FROM audio_segments WHERE recording=? ORDER BY source,ordinal").all(recording);
    if (!segments.length) return { audio:false };
    const {files,stems} = segmentFiles(dir);
    const {source} = this.recordingState(recording);
    const missingTrack = source !== "mic" && !segments.some(s => s.source === "system") ? "Mac" :
      source !== "system" && !segments.some(s => s.source === "mic") ? "マイク" : undefined;
    let audioProblem: string | undefined;
    const gap = segments.some((segment,i) => {
      const prior = segments[i-1];
      return segment.ordinal !== (prior?.source === segment.source ? prior.ordinal + 1 : 0);
    });
    if (gap || stems.size !== segments.length || segments.some(s => !files.has(s.filename))) {
      audioProblem = "録音ファイルの一部が見つからないため、文字起こしを更新できません。";
    } else if (segments.some(s => !files.has(s.filename.replace(/\.caf$/, ".start")))) {
      audioProblem = "録音開始時刻のファイルがないため、文字起こしを更新できません。";
    }
    return { audio:true, missingTrack, audioProblem };
  }

  audioDirectory(id: InputId<"meeting">, input: InputId<"recording">) {
    const recording = storageId("recording",input);
    if (!this.db.query<{recording:RecordingId}, [string,MeetingId,RecordingId]>(`
      SELECT r.id AS recording FROM recordings r JOIN meetings m ON m.id=r.meeting
      WHERE m.workspace=? AND r.meeting=? AND r.id=? LIMIT 1`).get(this.workspace,storageId("meeting",id),recording)) {
      throw new Error("録音が見つかりません。");
    }
    if (this.pending.has(recording)) this.finish(recording, "interrupted");
    const { audio, audioProblem } = this.audioStatus(recording);
    if (audioProblem) throw new Error(audioProblem);
    if (!audio) throw new Error("保存された音声がありません。");
    return join(this.root, recording);
  }

  beginTranscription(id: InputId<"meeting">, recording: InputId<"recording">, settings: TranscriptionPreferences): TranscriptionInput {
    const directory = this.audioDirectory(id, recording);
    const audio = this.retention.inspect(recording);
    this.transcriptions.start(recording, settings);
    return {directory,recording,audio};
  }

  saveTranscript(input: InputId<"recording"> | TranscriptionInput, lines: Utterance[]) {
    const recording = storageId("recording",typeof input === "string" ? input : input.recording);
    this.db.transaction(() => {
      const { audioProblem, audio, missingTrack } = this.audioStatus(recording);
      if (audioProblem) throw new Error(audioProblem);
      const verified = typeof input === "string" ? undefined : this.retention.verify(recording,input.audio);
      const completed = Date.now();
      appendTranscriptRevision(this.db, recording, lines, completed);
      this.db.run<[number|null,string]>("UPDATE recordings SET batch_completed_at=? WHERE id=?",[completed,recording]);
      this.transcriptions.complete(recording);
      if (verified && audio && !missingTrack && lines.some(line=>line.text.trim())) this.retention.completed(recording,completed,verified);
    })();
  }
}
