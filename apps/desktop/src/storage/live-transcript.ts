import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { ConfirmedCursor, ConfirmedLine, ConfirmedPage, Utterance } from "../contract/media";
import { appendTranscriptRevision } from "./transcript-revisions";
import { SpeechJournal } from "./speech-journal";

export type LiveLine = {position:number;text:string};
export type LiveShot = {position:number;id:string;crop:string|null};

export class LiveTranscript {
  constructor(private db:Database) {}

  lines(recording:string,after:number,limit:number) {
    return this.db.query<LiveLine, [InputId<"recording">,number,number]>(`SELECT rowid position,text FROM live_utterances
      WHERE recording=? AND rowid>? ORDER BY rowid LIMIT ?`).all(recording,after,limit);
  }

  latestShot(recording:InputId<"recording">) {
    return this.db.query<{position:number}, [InputId<"recording">]>("SELECT coalesce(max(rowid),0) position FROM screenshots WHERE recording=?").get(recording)!.position;
  }

  shots(recording:string,after:number,limit:number) {
    return this.db.query<LiveShot, [InputId<"recording">,number,number]>(`SELECT s.rowid position,s.id,e.crop FROM screenshots s
      LEFT JOIN shot_edits e ON e.shot=s.id LEFT JOIN shot_info i ON i.shot=s.id
      WHERE s.recording=? AND s.rowid>? AND coalesce(i.hidden,0)=0 ORDER BY s.rowid LIMIT ?`).all(recording,after,limit);
  }

  visible(recording:string,shot:LiveShot) {
    return !!this.db.query<{"1":number}, [InputId<"recording">,string,string|null]>(`SELECT 1 FROM screenshots s LEFT JOIN shot_edits e ON e.shot=s.id LEFT JOIN shot_info i ON i.shot=s.id
      WHERE s.recording=? AND s.id=? AND coalesce(i.hidden,0)=0 AND e.crop IS ?`).get(recording,shot.id,shot.crop);
  }

  append(recording:string, line:Utterance) {
    const result = this.db.query<never, [string|null,number|null,number|null,string,string]>(`INSERT INTO live_utterances SELECT id,?,?,?,? FROM recordings WHERE id=? AND status='recording'`)
      .run(line.source,line.startMs,line.endMs,line.text,recording);
    if (!result.changes) throw new Error("発話の保存先が見つかりません。");
  }

  follow(recording: string, directory: string) {
    const journal = new SpeechJournal(directory);
    const ingest = this.db.transaction(() => journal.read(line => this.append(recording, line)));
    let active = true;
    return () => {
      if (!active) return false;
      // A rollback leaves the file cursor ahead of SQLite. Reconcile from the start at stop.
      active = false;
      active = ingest();
      return active;
    };
  }

  reconcile(recording: string, journal: SpeechJournal) {
    const saved = this.db.query<Utterance, [InputId<"recording">]>(`SELECT source, text, start_ms startMs, end_ms endMs
      FROM live_utterances WHERE recording=? ORDER BY rowid`).all(recording);
    let matched = 0;
    const complete = journal.read((line, sequence) => {
      const prior = saved[sequence - 1];
      if (!prior) this.append(recording, line);
      else if (prior.source === line.source && prior.text === line.text && prior.startMs === line.startMs && prior.endMs === line.endMs) matched++;
    }, true);
    return complete && matched === saved.length;
  }

  head(recording:string) {
    return this.db.query<{position:number}, [InputId<"recording">]>(`SELECT rowid position FROM live_utterances
      WHERE recording=? ORDER BY rowid DESC LIMIT 1`).get(recording)?.position ?? 0;
  }

  page(recording:string, cursor?:ConfirmedCursor):ConfirmedPage {
    if (cursor !== undefined && (!cursor || !["before","after"].includes(cursor.direction) ||
        !Number.isSafeInteger(cursor.position) || cursor.position < 0)) {
      throw new Error("文字起こしの表示位置が不正です。");
    }
    const forward = cursor?.direction === "after";
    const range = forward ? "rowid > ? ORDER BY rowid" : "rowid < ? ORDER BY rowid DESC";
    using rows = this.db.prepare<ConfirmedLine, [InputId<"recording">,number]>(`SELECT rowid position,source,text
      FROM live_utterances WHERE recording=? AND ${range} LIMIT 30`);
    const lines:ConfirmedLine[] = [];
    let size = 0;
    for (const line of rows.iterate(recording,cursor?.position ?? Number.MAX_SAFE_INTEGER)) {
      if (lines.length && size + line.text.length > 64_000) break;
      size += line.text.length;
      lines.push(line);
    }
    if (!forward) lines.reverse();
    const earlier = !!lines.length && !!this.db.query<{"1":number}, [InputId<"recording">,number]>("SELECT 1 FROM live_utterances WHERE recording=? AND rowid<? LIMIT 1")
      .get(recording,lines[0]!.position);
    return {lines,earlier,newer:!!lines.length && lines.at(-1)!.position < this.head(recording)};
  }

  finalize(recording:string) {
    const lines=this.db.query<Utterance, [InputId<"recording">]>(`SELECT u.source, u.text, u.start_ms+a.start_ms startMs, u.end_ms+a.start_ms endMs
      FROM live_utterances u LEFT JOIN audio_segments a ON a.recording=u.recording AND a.source=u.source AND a.ordinal=0
      WHERE u.recording=? ORDER BY startMs IS NULL,startMs,u.rowid`).all(recording);
    if (!lines.length) return;
    const revision=appendTranscriptRevision(this.db,recording,lines,Date.now());
    this.db.run<[string]>("INSERT INTO live_revisions VALUES (?)",[revision]);
    this.db.run<[InputId<"recording">]>("DELETE FROM live_utterances WHERE recording=?",[recording]);
  }
}
