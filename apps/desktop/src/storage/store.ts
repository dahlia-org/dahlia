import { Database } from "bun:sqlite";
import { existsSync, mkdirSync, readFileSync } from "node:fs";
import { join } from "node:path";
import type { LineCursor, LinePage, Meeting, MeetingEdit, MeetingPage, Recording, Revision, Shot, Utterance } from "../contract/api";
import { segmentFiles } from "./segments";
import { appendRevision, migrate } from "./schema";

export const databaseName = "dahlia-electrobun.sqlite";

export class Store {
  private db: Database;
  private workspace: string;

  constructor(private root: string) {
    mkdirSync(root, { recursive: true, mode: 0o700 });
    this.db = new Database(join(root, databaseName));
    try {
      this.db.exec("PRAGMA locking_mode = EXCLUSIVE; PRAGMA foreign_keys = ON; BEGIN EXCLUSIVE; COMMIT;");
      migrate(this.db, root);
      this.workspace = this.db.query<{id: string}, []>("SELECT id FROM workspaces WHERE personal = 1").get()!.id;
      const pending = this.db.query<{id:string}, []>(`SELECT id FROM recordings WHERE status='recording'
        OR (status='legacy' AND NOT EXISTS(SELECT 1 FROM audio_segments WHERE recording=recordings.id))`).all();
      for (const { id } of pending) this.finish(id, "interrupted");
    } catch (error) {
      this.db.close();
      throw error;
    }
  }

  close() { this.db.close(); }

  materialize(page: MeetingPage) {
    this.db.run(`INSERT INTO meetings(id,workspace,title,created,note) VALUES (?,?,?,?,?)
      ON CONFLICT(id) DO NOTHING`, [page.id, this.workspace, page.title.trim() || "新しいミーティング", page.created, page.note]);
  }

  edit({id,title,note}: MeetingEdit, draft?: MeetingPage) {
    if (typeof title !== "string" || typeof note !== "string") {
      throw new Error("タイトルまたはメモを確認してください。");
    }
    const unchanged = title.length > 120 && this.db.query(
      "SELECT 1 FROM meetings WHERE id=? AND workspace=? AND title=?",
    ).get(id, this.workspace, title);
    if (title.length > 120 && !unchanged) {
      throw new Error("タイトルまたはメモを確認してください。");
    }
    if (draft && !title.trim() && !note.trim()) return;
    this.db.transaction(() => {
      if (draft) this.materialize(draft);
      this.requireMeeting(id);
      this.db.run("UPDATE meetings SET title=?, note=? WHERE id=?", [unchanged ? title : title.trim() || "新しいミーティング", note, id]);
    })();
  }

  recover(workspace: string, page: MeetingPage) {
    if (workspace !== this.workspace) throw new Error("保存先が異なります。");
    if (this.details(page.id).meeting) return this.edit(page);
    if (!/^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(page.id) || !Number.isSafeInteger(page.created)) {
      throw new Error("未保存の会議を復元できません。");
    }
    this.edit(page, page);
  }

  requireMeeting(id: string) {
    if (!this.db.query("SELECT id FROM meetings WHERE id = ? AND workspace = ?").get(id, this.workspace)) {
      throw new Error("会議が見つかりません。");
    }
  }

  details(id?: string) {
    const list = this.db.query<Meeting, [string]>(
      "SELECT id, title, created FROM meetings WHERE workspace = ? ORDER BY created DESC, rowid DESC",
    ).all(this.workspace);
    const selected = id === undefined ? list[0] : list.find(item => item.id === id);
    const meeting = selected ? this.db.query<MeetingPage, [string]>(
      "SELECT id,title,created,note FROM meetings WHERE id=?",
    ).get(selected.id) : null;
    const recordings: Recording[] = [];
    if (meeting) {
      const rows = this.db.query<{id:string; created:number; status:string}, [string]>(
        "SELECT id, coalesce(started,created) AS created, status FROM recordings WHERE meeting = ? ORDER BY created, rowid",
      ).all(meeting.id);
      for (const row of rows) {
        const revisions = this.db.query<Revision, [string]>(`
          SELECT r.id,r.created FROM transcript_revisions r JOIN transcripts t ON t.id=r.transcript
          WHERE t.recording=? ORDER BY (r.id=t.current_revision) DESC,r.rowid DESC`).all(row.id);
        const audio = this.audioStatus(row.id);
        if (audio.audio || revisions.length || row.status === "recording") {
          recordings.push({id:row.id, created:row.created, interrupted:row.status === "interrupted", ...audio, revisions});
        }
      }
    }
    const shots = meeting ? this.db.query<Shot, [string]>(
      "SELECT id, created, recording, offset_ms AS offsetMs FROM screenshots WHERE meeting = ? ORDER BY created DESC, rowid DESC",
    ).all(meeting.id) : [];
    return { workspace:this.workspace, list, meeting, recordings, shots };
  }

  begin(id: string, draft?: MeetingPage) {
    if (!draft) this.requireMeeting(id);
    const recording = crypto.randomUUID();
    mkdirSync(join(this.root, recording));
    this.db.transaction(() => {
      if (draft) this.materialize(draft);
      this.db.run("INSERT INTO recordings(id,meeting,created,status) VALUES (?,?,?,'recording')", [recording,id,Date.now()]);
    })();
    return recording;
  }

  started(recording: string, time: number) {
    this.db.run("UPDATE recordings SET started=? WHERE id=?", [time, recording]);
  }

  stopped(recording: string, time: number) {
    this.db.run("UPDATE recordings SET ended=? WHERE id=? AND status='recording' AND ended IS NULL", [time,recording]);
  }

  private nativeEnd(recording: string) {
    const file = join(this.root,recording,"capture.end");
    if (!existsSync(file)) return null;
    const time = Number(readFileSync(file,"utf8"));
    return Number.isSafeInteger(time) && time > 0 ? time : null;
  }

  finish(recording: string, status: "finished" | "interrupted") {
    const dir = join(this.root, recording);
    const {files,stems} = segmentFiles(dir);
    const segments = Array.from(stems, stem => {
      const [source, number] = stem.split("-");
      const start = stem + ".start";
      const seconds = files.has(start) ? Number(readFileSync(join(dir,start), "utf8")) : NaN;
      return {filename:stem+".caf", source:source!, ordinal:Number(number ?? 0), seconds};
    });
    const origin = Math.min(...segments.map(s => s.seconds).filter(Number.isFinite));
    this.db.transaction(() => {
      for (const s of segments) {
        this.db.run("INSERT INTO audio_segments VALUES (?,?,?,?,?,?)", [
          crypto.randomUUID(), recording, s.source, s.ordinal, s.filename,
          Number.isFinite(s.seconds) ? Math.round((s.seconds - origin) * 1000) : null,
        ]);
      }
      const end = this.nativeEnd(recording) ?? (status === "finished" ? Date.now() : null);
      if (end !== null) {
        this.db.run("UPDATE recordings SET ended=? WHERE id=? AND (ended IS NULL OR ended>?)", [end,recording,end]);
      }
      this.db.run("UPDATE recordings SET status=? WHERE id=? AND status='recording'", [status, recording]);
      // Capture may finish between the screenshot query and the helper publishing its cutoff.
      this.db.run(`UPDATE screenshots SET recording=NULL, offset_ms=NULL WHERE recording=?
        AND created >= (SELECT ended FROM recordings WHERE id=?)`, [recording,recording]);
    })();
  }

  private audioStatus(recording: string) {
    const dir = join(this.root, recording);
    const segments = this.db.query<{filename:string; source:string; ordinal:number}, [string]>(
      "SELECT filename, source, ordinal FROM audio_segments WHERE recording=? ORDER BY source,ordinal",
    ).all(recording);
    if (!segments.length) return { audio:false };
    const {files,stems} = segmentFiles(dir);
    const missingTrack = !segments.some(s => s.source === "system") ? "Mac" :
      !segments.some(s => s.source === "mic") ? "マイク" : undefined;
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

  directory(id: string, recording: string) {
    this.requireMeeting(id);
    if (!this.db.query("SELECT id FROM recordings WHERE meeting = ? AND id = ?").get(id, recording)) {
      throw new Error("録音が見つかりません。");
    }
    const dir = join(this.root, recording);
    const { audioProblem } = this.audioStatus(recording);
    if (audioProblem) throw new Error(audioProblem);
    return dir;
  }

  save(recording: string, lines: Utterance[]) {
    this.db.transaction(() => {
      const { audioProblem } = this.audioStatus(recording);
      if (audioProblem) throw new Error(audioProblem);
      appendRevision(this.db, recording, lines, Date.now());
    })();
  }

  lines(id: string, revision: string, cursor: LineCursor = {ordinal:0, offset:0}): LinePage {
    this.requireMeeting(id);
    const {ordinal, offset} = cursor;
    if (![ordinal,offset].every(n => Number.isSafeInteger(n) && n >= 0 && n < Number.MAX_SAFE_INTEGER)) {
      throw new Error("文字起こしの表示位置が不正です。");
    }
    // Legacy transcripts can occupy a single segment. Bound both rows and text.
    const limit = 100, chars = 4096;
    type Row = Utterance & { ordinal: number; size: number };
    const rows = this.db.query<Row, [number,number,number,string,string,number,number]>(`
      SELECT s.ordinal,s.source,s.start_ms AS startMs,s.end_ms AS endMs,length(s.text) AS size,
        substr(s.text,CASE WHEN s.ordinal=? THEN ? ELSE 1 END,?) AS text
      FROM transcript_segments s JOIN transcript_revisions v ON v.id=s.revision
      JOIN transcripts t ON t.id=v.transcript JOIN recordings r ON r.id=t.recording
      WHERE r.meeting=? AND s.revision=? AND s.ordinal>=? ORDER BY s.ordinal LIMIT ?
    `).all(ordinal,offset+1,chars,id,revision,ordinal,limit+1);
    const lines: Utterance[] = [];
    for (const {ordinal:index,size,...line} of rows) {
      if (lines.length === limit) return {lines,next:{ordinal:index,offset:0}};
      lines.push(line);
      const end = (index === ordinal ? offset : 0) + chars;
      if (end < size) return {lines,next:{ordinal:index,offset:end}};
    }
    return {lines};
  }

  addShot(id: string, jpeg: Uint8Array, created: number, draft?: MeetingPage) {
    const candidate = this.db.query<{id:string;started:number},[string,number,number]>(`
      SELECT id,started FROM recordings WHERE meeting=? AND started<=?
        AND ((status='recording' AND ended IS NULL) OR ended>?) ORDER BY started DESC LIMIT 1`).get(id,created,created);
    const end = candidate && this.nativeEnd(candidate.id);
    const session = end != null && created >= end ? null : candidate;
    this.db.transaction(() => {
      if (draft) this.materialize(draft);
      this.db.run("INSERT INTO screenshots VALUES (?, ?, ?, ?, ?, ?)", [
        crypto.randomUUID(), id, created, jpeg, session?.id ?? null, session ? created - session.started : null,
      ]);
    })();
  }

  image(id: string, shot: string) {
    this.requireMeeting(id);
    const row = this.db.query<{jpeg: Uint8Array}, [string, string]>(
      "SELECT jpeg FROM screenshots WHERE meeting = ? AND id = ?",
    ).get(id, shot);
    if (!row) throw new Error("画像が見つかりません。");
    return "data:image/jpeg;base64," + Buffer.from(row.jpeg).toString("base64");
  }
}
