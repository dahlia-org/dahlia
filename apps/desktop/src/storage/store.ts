import { storageId, type InputId, type MeetingId, type RecordingId } from "../contract/ids";
import { Database } from "bun:sqlite";
import { mkdirSync } from "node:fs";
import { join } from "node:path";
import { dataFolder } from "./directory";
import type { MeetingEdit, MeetingPage, NoteCopy, PendingMeetingEdit } from "../contract/library";
import { sameOccurrence, type CalendarEntry, type Occurrence } from "../contract/calendar";
import { linePageCharacters } from "../contract/media";
import type { Crop, LineCursor, LineHit, LinePage, ShotRevision, Utterance } from "../contract/media";
import { imageFormat, screenshotFormats } from "../contract/screenshot-format";
import { migrate } from "./schema";
import { Library } from "./library";
import { SearchBenchmark } from "./search-benchmark";
import { SearchIndex } from "./search-index";
import { Documents } from "./documents";
import { SummaryDocuments } from "./summary-documents";
import { SummaryExports } from "./summary-exports";
import { AssistantStore } from "./assistant";
import { PreferenceStore } from "./preferences";
import { ChatPlugins } from "./chat-plugins";
import { TaskStore } from "./tasks";
import { DelegationStore } from "./delegations";
import { ThreadRuns } from "./thread-runs";
import { LocalBackups } from "./backups";
import { RecordingStore } from "./recordings";
import { LiveTranscript } from "./live-transcript";
import { TranscriptFeed } from "./transcript-feed";
import { PublishedMedia } from "./published-media";
import { ImageJobs } from "./image-jobs";
import { checkedCrop, ImageAnalysis, meetingShots } from "./image-analysis";
import { meetingId, restoreNoteCopy, verifyNote } from "./notes";

export const databaseName = "dahlia-electrobun.sqlite";

export class Store {
  private db: Database;
  private closed = false;
  readonly workspace: string;
  readonly library: Library;
  readonly searchBenchmark: SearchBenchmark;
  readonly searchIndex: SearchIndex;
  readonly documents: Documents;
  readonly summaryDocuments: SummaryDocuments;
  readonly summaryExports: SummaryExports;
  readonly assistant: AssistantStore;
  readonly preferences: PreferenceStore;
  readonly plugins: ChatPlugins;
  readonly tasks: TaskStore;
  readonly delegations:DelegationStore;
  readonly threadRuns:ThreadRuns;
  readonly backups: LocalBackups;
  readonly recordings: RecordingStore;
  readonly live: LiveTranscript;
  readonly feed: TranscriptFeed;
  readonly published: PublishedMedia;
  readonly imageJobs: ImageJobs;
  readonly imageAnalysis: ImageAnalysis;

  constructor(private root: string,connectionId?:string,userHome=root) {
    mkdirSync(root, { recursive: true, mode: 0o700 });
    this.db = new Database(join(root, databaseName));
    try {
      this.db.exec("PRAGMA locking_mode = EXCLUSIVE; PRAGMA foreign_keys = ON; PRAGMA secure_delete = ON;");
      this.db.run("BEGIN EXCLUSIVE");
      this.db.run("COMMIT");
      migrate(this.db);
      this.live = new LiveTranscript(this.db);
      this.workspace = this.db.query<{id:string}, []>("SELECT id FROM workspaces WHERE personal = 1").get()!.id;
      this.feed = new TranscriptFeed(this.db,this.workspace,root);
      this.backups = new LocalBackups(this.db,root,this.workspace);
      this.searchIndex = new SearchIndex(this.db, () => this.backups.snapshotInProgress);
      this.published = new PublishedMedia(this.db, this.workspace, this.searchIndex);
      this.library = new Library(this.db, this.workspace, this.searchIndex);
      this.searchBenchmark = new SearchBenchmark(this.db, this.workspace, this.searchIndex);
      this.documents = new Documents(this.db, this.workspace);
      this.summaryDocuments = new SummaryDocuments(this.db, this.workspace, this.documents);
      this.summaryExports = new SummaryExports(this.db, this.workspace);
      this.preferences = new PreferenceStore(this.db, this.workspace);
      this.plugins = new ChatPlugins(this.db);
      const skillHome=root===join(userHome,dataFolder()) ? userHome : root;
      this.assistant = new AssistantStore(this.db,this.workspace,root,skillHome);
      const settings=this.preferences.read();
      if (settings.analyzeCaptures || settings.summaryImages) {
        this.preferences.save({...settings,analyzeCaptures:false,summaryImages:false});
      }
      this.imageJobs = new ImageJobs(this.db,this.workspace);
      this.imageAnalysis = new ImageAnalysis(this.db,this.imageJobs);
      this.imageJobs.recover();
      this.tasks = new TaskStore(this.db, this.workspace, this.assistant, this.preferences);
      this.delegations = new DelegationStore(this.db,this.workspace);
      this.threadRuns = new ThreadRuns(this.db,this.assistant);
      this.threadRuns.recover(this.preferences.read().continueAfterRestart ? connectionId : undefined);
      this.recordings = new RecordingStore(this.db,root,this.workspace,this.live,this.tasks.recordings);
    } catch (error) {
      this.db.close();
      throw error;
    }
  }

  close() {
    if (this.closed) return;
    this.searchIndex.close();
    try {
      this.db.run("PRAGMA locking_mode = NORMAL");
      this.db.run("SELECT 1 FROM sqlite_schema LIMIT 1");
    } finally {
      this.db.close();
      this.closed = true;
    }
  }

  materialize(page: MeetingPage, item = this.library.draftEvent(page)) {
    this.db.transaction(() => {
      const inserted = this.db.run<[string,string,string,number,string,string,string|null]>(`INSERT INTO meetings(id,workspace,title,created,note,project_id)
        VALUES (?,?,?,?,?,(SELECT id FROM projects WHERE workspace=? AND id=?)) ON CONFLICT(id) DO NOTHING`,
      [page.id, this.workspace, page.title.trim() || "新しいミーティング", page.created, page.note, this.workspace, page.initialProject ?? null]);
      if (inserted.changes && item) {
        this.library.link(item,page.id);
        this.library.organize({id:page.id,participants:this.library.eventParticipants(item)});
      }
    })();
  }

  edit({id,title,note,checkpoint,only}: MeetingEdit, draft?: MeetingPage, item?: CalendarEntry) {
    if (typeof title !== "string" || typeof note !== "string" || (only !== undefined && only !== "note" && only !== "title")) {
      throw new Error("タイトルまたはメモを確認してください。");
    }
    const unchanged = only !== "note" && title.length > 120 && this.db.query<{"1":number}, [string,string,string]>("SELECT 1 FROM meetings WHERE id=? AND workspace=? AND title=?",
    ).get(id, this.workspace, title);
    if (only !== "note" && title.length > 120 && !unchanged) {
      throw new Error("タイトルまたはメモを確認してください。");
    }
    if (draft && !title.trim() && !note.trim()) {
      if (only !== "note") draft.title = "";
      return;
    }
    if (only !== "title" && checkpoint!==undefined) verifyNote(checkpoint,note);
    this.db.transaction(() => {
      if (draft) this.materialize(draft,item);
      this.requireMeeting(id);
      const name = unchanged ? title : title.trim() || "新しいミーティング";
      if (only === "title") {
        this.db.run<[string,string]>("UPDATE meetings SET title=? WHERE id=?", [name, id]);
        return;
      }
      if (checkpoint!==undefined) {
        this.db.run<[string,string]>(`INSERT INTO meeting_notes(meeting,checkpoint) VALUES(?,?)
          ON CONFLICT(meeting) DO UPDATE SET checkpoint=excluded.checkpoint`,[id,checkpoint]);
      } else if (this.db.query<{"1":number}, [string,string]>(`SELECT 1 FROM meetings JOIN meeting_notes ON meeting=id WHERE id=? AND note<>?`).get(id,note)) {
        throw new Error("書式付きメモを再読み込みしてください。");
      }
      if (only === "note") this.db.run<[string,string]>("UPDATE meetings SET note=? WHERE id=?", [note, id]);
      else this.db.run<[string,string,string]>("UPDATE meetings SET title=?, note=? WHERE id=?", [name, note, id]);
    })();
  }

  recover(workspace: string, page: PendingMeetingEdit, resolve?:(slot:Occurrence)=>Promise<CalendarEntry>) {
    if (workspace !== this.workspace) throw new Error("保存先が異なります。");
    if (!page || typeof page.id !== "string" || !page.id) throw new Error("未保存の会議を復元できません。");
    if (this.details(page.id).meeting) return this.edit(page);
    if (!meetingId.test(page.id) || !Number.isSafeInteger(page.created)) {
      throw new Error("未保存の会議を復元できません。");
    }
    const slot=page.initialOccurrence;
    if (slot === undefined) return this.edit({...page, only:undefined}, page);
    if (!resolve || !slot || typeof slot.event!=="string" || !slot.event || slot.start!==page.created) {
      throw new Error("未保存の会議を復元できません。");
    }
    if (!page.title.trim() && !page.note.trim()) return;
    return resolve(slot).then(item=>{
      if (!sameOccurrence(item,slot) || this.details(page.id).meeting) throw new Error("未保存の会議を復元できません。");
      const only=page.only==="note" && page.title===item.title ? "note" : undefined;
      this.edit({...page,only},page,item);
    });
  }

  restoreNoteCopy(request: NoteCopy) {
    return restoreNoteCopy(this.db, this.workspace, request);
  }

  requireMeeting(id: InputId<"meeting">) {
    if (this.meetingTitle(id) === undefined) throw new Error("会議が見つかりません。");
  }

  meetingTitle(id: InputId<"meeting">) {
    return id ? this.db.query<{title:string}, [MeetingId,string]>("SELECT title FROM meetings WHERE id=? AND workspace=?")
      .get(storageId("meeting",id),this.workspace)?.title : undefined;
  }

  details(id?: InputId<"meeting">) {
    const selected = id ?? this.library.search({}).items[0]?.id;
    const row = selected ? this.db.query<{meeting:MeetingId; title:string; created:number; note:string; checkpoint:string|null}, [MeetingId,string]>(`
      SELECT id AS meeting, title, created, note,
        (SELECT checkpoint FROM meeting_notes WHERE meeting = meetings.id) AS checkpoint
      FROM meetings WHERE id=? AND workspace=?`).get(storageId("meeting",selected),this.workspace) : null;
    const meeting: MeetingPage | null = row && {
      id:row.meeting, title:row.title, created:row.created, note:row.note,
      ...row.checkpoint !== null && {checkpoint:row.checkpoint},
    };
    const recordings = row ? this.recordings.forMeeting(row.meeting) : [];
    const shots = meeting ? this.shots(meeting.id) : [];
    return { workspace:this.workspace, meeting, recordings, shots,
      metadata: meeting ? this.library.metadata(meeting.id) : undefined };
  }

  shots(id:string) {
    this.requireMeeting(id);
    return meetingShots(this.db,id);
  }

  beginRecording(id: InputId<"meeting">, draft?: MeetingPage, source: "both" | "mic" | "system" = "both", occurrence?: Occurrence) {
    if (!draft) this.requireMeeting(id);
    const recording = storageId("recording",crypto.randomUUID());
    const directory = join(this.root, recording);
    const consumed = this.db.transaction(() => {
      if (draft) this.materialize(draft);
      this.db.run<[RecordingId,MeetingId,number,typeof source]>(
        "INSERT INTO recordings(id,meeting,created,status,source) VALUES (?,?,?,'recording',?)",
        [recording,storageId("meeting",id),Date.now(),source]);
      const slot = occurrence ?? this.db.query<Occurrence, [InputId<"meeting">]>("SELECT event,start FROM calendar_links WHERE meeting=?").get(id);
      if (slot) this.library.reserve(slot, false);
      mkdirSync(directory, {mode:0o700});
      return slot;
    })();
    if (consumed) this.library.cancelPendingReservation(consumed);
    return {recording, directory};
  }

  locateLine(id:string, query:string) {
    this.requireMeeting(id);
    if (typeof query !== "string" || !query.trim() || query.length>256) throw new Error("検索条件を確認してください。");
    return this.db.query<LineHit, [string,InputId<"meeting">]>(`
      SELECT r.id AS recording,t.current_revision AS revision,s.ordinal,instr(lower(s.text),lower(?1))-1 AS "offset"
      FROM recordings r JOIN transcripts t ON t.recording=r.id JOIN transcript_segments s ON s.revision=t.current_revision
      WHERE r.meeting=?2 AND instr(lower(s.text),lower(?1))
      ORDER BY coalesce(r.started,r.created) DESC,r.rowid DESC,s.ordinal LIMIT 1`).get(query.trim(),id);
  }

  lines(id: string, revision: string, cursor: LineCursor = {ordinal:0, offset:0}): LinePage {
    this.requireMeeting(id);
    const {ordinal, offset} = cursor;
    if (![ordinal,offset].every(n => Number.isSafeInteger(n) && n >= 0 && n < Number.MAX_SAFE_INTEGER)) {
      throw new Error("文字起こしの表示位置が不正です。");
    }
    // Legacy transcripts can occupy a single segment. Bound both rows and text.
    const limit = 100, chars = linePageCharacters;
    type Row = Utterance & { ordinal: number; size: number };
    const rows = this.db.query<Row, [number,number,number,InputId<"meeting">,string,number,number]>(`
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

  saveCapture(id:string,frame:{image:Uint8Array;created:number;edit?:{crop:Crop;image:Uint8Array}},connection?:string,draft?:MeetingPage) {
    return this.db.transaction(()=>{
      const shot=this.addShot(id,frame.image,frame.created,draft,frame.edit);
      this.imageJobs.enqueue(shot,this.preferences.read(),connection);
      return shot;
    })();
  }

  addShot(id: string, image: Uint8Array, created: number, draft?: MeetingPage, edit?:{crop:Crop;image:Uint8Array}) {
    const candidate = this.db.query<{id:string; started:number}, [InputId<"meeting">,number,number]>(`
      SELECT id,started FROM recordings WHERE meeting=? AND started<=?
        AND ((status='recording' AND ended IS NULL) OR ended>?) ORDER BY started DESC LIMIT 1`).get(id,created,created);
    const end = candidate && this.recordings.nativeEnd(candidate.id);
    const session = end != null && created >= end ? null : candidate;
    const shot = crypto.randomUUID();
    this.db.transaction(() => {
      if (draft) this.materialize(draft);
      this.db.run<[string,string,number,Uint8Array,string|null,number|null]>("INSERT INTO screenshots VALUES (?, ?, ?, ?, ?, ?)", [
        shot, id, created, image, session?.id ?? null, session ? created - session.started : null,
      ]);
      if (edit) {
        if (!edit.image.length) throw new Error("切り抜きに失敗しました。");
        this.db.run<[string,string|null,Uint8Array|null]>("INSERT INTO shot_edits VALUES (?,0,?,?,'')",[shot,JSON.stringify(checkedCrop(edit.crop)),edit.image]);
      }
    })();
    return shot;
  }

  requireImageVersion({id,shot,version}:ShotRevision) {
    this.requireMeeting(id);
    const row=this.db.query<{version:number}, [InputId<"meeting">,string]>(`SELECT coalesce(e.version,0) version
      FROM screenshots s LEFT JOIN shot_edits e ON e.shot=s.id WHERE s.meeting=? AND s.id=?`).get(id,shot);
    if (!row) throw new Error("画像が見つかりません。");
    if (row.version!==version) throw new Error("画像が変更されました。開き直してください。");
  }

  imageBytes(id: string, shot: string, original=false) {
    this.requireMeeting(id);
    const row = this.db.query<{jpeg:Uint8Array}, [number,InputId<"meeting">,string]>(`SELECT CASE WHEN ? THEN s.jpeg ELSE coalesce(e.jpeg,s.jpeg) END jpeg FROM screenshots s
        LEFT JOIN shot_edits e ON e.shot=s.id WHERE s.meeting=? AND s.id=?`,
    ).get(Number(original),id,shot);
    if (!row) throw new Error("画像が見つかりません。");
    return row.jpeg;
  }

  image(id:string,shot:string,original=false) {
    const bytes=this.imageBytes(id,shot,original);
    return `data:${screenshotFormats[imageFormat(bytes)].mime};base64,${Buffer.from(bytes).toString("base64")}`;
  }

  imageText(id:string,shot:string) {
    this.requireMeeting(id);
    return this.db.query<{text:string}, [InputId<"meeting">,string]>(`SELECT e.recognized_text text FROM shot_edits e JOIN screenshots s ON s.id=e.shot
      WHERE s.meeting=? AND e.shot=?`).get(id,shot)?.text ?? "";
  }

  editImage(id:string,shot:string,version:number,crop:Crop|null,image:Uint8Array|null,text:string) {
    this.db.transaction(()=>{
      this.requireMeeting(id);
      const recognized=this.imageAnalysis.edited(shot,crop,text);
      const region=crop ? JSON.stringify(checkedCrop(crop)) : null;
      if (Boolean(crop)!==Boolean(image?.length) || !this.db.run<[number,string|null,Uint8Array|null,string,InputId<"meeting">,string,number]>(`INSERT INTO shot_edits
        SELECT s.id,?,?,?,? FROM screenshots s LEFT JOIN shot_edits e ON e.shot=s.id
        WHERE s.meeting=? AND s.id=? AND coalesce(e.version,0)=?
        ON CONFLICT(shot) DO UPDATE SET version=excluded.version,crop=excluded.crop,jpeg=excluded.jpeg,recognized_text=excluded.recognized_text`,
        [version+1,region,image,recognized,id,shot,version]).changes) throw new Error("画像が変更されました。開き直してください。");
    })();
  }
}
