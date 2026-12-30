import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { canvasData } from "../contract/canvas";
import { linePageCharacters, type Utterance } from "../contract/media";
import type { DocumentEdit, DocumentPage, LibraryRequests, SummarySource } from "../contract/library";
import type { SummaryDocument } from "../contract/summary-document";
import { readSummarySource, writeSummarySource } from "./summary-sources";
import { hasSummaryContent } from "./summary-links";
import { meetingShots } from "./image-analysis";
import { detachSummaryImages, savedStructure } from "./summary-structure";

export class Documents {
  constructor(private db: Database, private workspace: string) {}

  private head({id,kind}: LibraryRequests["document"]["params"]) {
    if (kind !== "summary" && kind !== "canvas") throw new Error("文書の種類が不正です。");
    const row = this.db.query<{current:string|null; version:string|null}, [string,string,string]>(`
      SELECT coalesce(d.change_token,d.current) AS "current",d.current AS version FROM meetings m
      LEFT JOIN documents d ON m.id=d.meeting AND d.kind=? WHERE m.id=? AND m.workspace=?`).get(kind,id,this.workspace);
    if (!row) throw new Error("会議が見つかりません。");
    return row;
  }

  current(key:LibraryRequests["document"]["params"]) {
    return this.head(key).current;
  }

  deleteCanvas({id,base}:LibraryRequests["deleteCanvas"]["params"]) {
    this.db.transaction(()=>{
      if (!base || this.current({id,kind:"canvas"})!==base) throw new Error("新しい版があります。");
      this.db.run<[InputId<"meeting">]>("DELETE FROM documents WHERE meeting=? AND kind='canvas'",[id]);
      this.db.run<[InputId<"meeting">]>("DELETE FROM document_versions WHERE meeting=? AND kind='canvas'",[id]);
    })();
  }

  read({id,kind,revision}: LibraryRequests["document"]["params"]): DocumentPage {
    const {current,version:currentVersion} = this.head({id,kind});
    const history = this.db.query<DocumentPage["history"][number], [InputId<"meeting">,string]>("SELECT id,created,origin FROM document_versions WHERE meeting=? AND kind=? ORDER BY rowid DESC").all(id,kind);
    const selected = revision===undefined || revision===current ? currentVersion : revision;
    if (selected === null) return {current:null,body:"",history};
    const version = this.db.query<{body:string}, [string,string,InputId<"meeting">]>("SELECT body FROM document_versions WHERE id=? AND kind=? AND meeting=?").get(selected,kind,id);
    if (!version) throw new Error("指定された版が見つかりません。");
    if (kind==="canvas") canvasData(version.body);
    const page:DocumentPage = {current,currentVersion:currentVersion ?? undefined,body:version.body,history};
    if (kind==="summary") page.source=readSummarySource(this.db,selected);
    return page;
  }

  hasSummary(id:string,page:DocumentPage) {
    return hasSummaryContent(page.body,()=>meetingShots(this.db,id),
      page.currentVersion ? savedStructure(this.db,page.currentVersion) : undefined);
  }

  summaryRevisions(id:string) {
    return this.db.query<{revision:string}, [string,string]>(`SELECT t.current_revision revision FROM meetings m
      JOIN recordings r ON r.meeting=m.id JOIN transcripts t ON t.recording=r.id
      WHERE m.workspace=? AND m.id=? AND t.current_revision IS NOT NULL ORDER BY r.rowid`).all(this.workspace,id).map(row=>row.revision);
  }

  save(edit: DocumentEdit, origin = "編集", source?:SummarySource, structure?: SummaryDocument) {
    const {id,kind,base,body,restoreFrom} = edit;
    if (typeof body !== "string") throw new Error("本文を確認してください。");
    if (kind==="canvas") canvasData(body);
    return this.db.transaction(() => {
      const page = this.read({id,kind});
      if (page.current !== base) throw new Error("新しい版があります。編集中の本文をコピーし、読み直してください。");
      if (restoreFrom!==undefined) {
        if (!page.current || !page.history.some(item=>item.id===restoreFrom) || restoreFrom===page.currentVersion) {
          throw new Error("復元元の版を確認してください。");
        }
        const original = this.read({id,kind,revision:restoreFrom});
        if (original.body!==body) throw new Error("復元元の本文が異なります。");
        if (kind==="summary") {
          this.db.run<[string,string|null,InputId<"meeting">,string]>("UPDATE documents SET current=?,change_token=? WHERE meeting=? AND kind=?",[restoreFrom,crypto.randomUUID(),id,kind]);
          return this.read({id,kind});
        }
        origin = "復元";
      } else if (page.body === body && !structure) return page;
      const current = crypto.randomUUID();
      this.db.run<[string,string,string,string,number,string]>("INSERT INTO document_versions VALUES (?,?,?,?,?,?)", [current,id,kind,body,Date.now(),origin]);
      if (structure && kind === "summary") this.db.run<[string,string]>("INSERT INTO summary_documents VALUES (?,?)", [current, JSON.stringify(structure)]);
      if (source && kind==="summary") writeSummarySource(this.db,id,current,source);
      this.db.run<[string,string,string]>(`INSERT INTO documents(meeting,kind,current) VALUES (?,?,?) ON CONFLICT(meeting,kind)
        DO UPDATE SET current=excluded.current,change_token=NULL`,
        [id,kind,current]);
      return this.read({id,kind});
    })();
  }

  deleteShots({id,shots}: LibraryRequests["deleteShots"]["params"]) {
    this.db.transaction(()=>{
      const ids=new Set<string>();
      const lookup=this.db.query<{version:number}, [string,string,string]>(`SELECT coalesce(e.version,0) version FROM screenshots s
        JOIN meetings m ON s.meeting=m.id LEFT JOIN meeting_info info ON info.meeting=m.id
        LEFT JOIN shot_edits e ON e.shot=s.id WHERE s.id=? AND m.id=? AND m.workspace=? AND coalesce(info.trashed,0)=0`);
      if (!Array.isArray(shots) || !shots.length) throw new Error("画像が見つかりません。");
      for (const shot of shots) {
        if (typeof shot?.id!=="string" || ids.has(shot.id) || !Number.isSafeInteger(shot.version) ||
          lookup.get(shot.id,id,this.workspace)?.version!==shot.version) throw new Error("画像が変更されました。開き直してください。");
        ids.add(shot.id);
      }
      detachSummaryImages(this.db,id,ids);
      const info=this.db.query<never, [string]>("DELETE FROM shot_info WHERE shot=?");
      const edits=this.db.query<never, [string]>("DELETE FROM shot_edits WHERE shot=?");
      const images=this.db.query<never, [InputId<"meeting">,string]>("DELETE FROM screenshots WHERE meeting=? AND id=?");
      for (const shot of ids) {
        info.run(shot);
        edits.run(shot);
        images.run(id,shot);
      }
    })();
  }

  annotate({id,shot,caption,hidden}: LibraryRequests["annotate"]["params"]) {
    this.db.transaction(()=>{
      if (typeof caption !== "string" || typeof hidden !== "boolean" || !this.db.run<[string,number,InputId<"meeting">,string,string]>(`INSERT INTO shot_info
        SELECT s.id,?,? FROM screenshots s JOIN meetings m ON m.id=s.meeting WHERE s.meeting=? AND s.id=? AND m.workspace=?
        ON CONFLICT(shot) DO UPDATE SET caption=excluded.caption,hidden=excluded.hidden`,
        [caption, Number(hidden),id,shot,this.workspace]).changes) throw new Error("画像の情報を保存できません。");
      this.db.run<[string]>("DELETE FROM image_jobs WHERE shot=? AND stage='model'",[shot]);
      this.db.run<[string]>("UPDATE image_jobs SET destination=NULL WHERE shot=?",[shot]);
      this.db.run<[string,string]>("UPDATE shot_analysis SET generated_caption=NULL WHERE shot=? AND generated_caption<>?",[shot,caption]);
    })();
  }

  restore({id,recording,revision}: LibraryRequests["restoreTranscript"]["params"]) {
    if (!this.db.run<[string|null,InputId<"recording">,string,string,string,string]>(`UPDATE transcripts SET current_revision=? WHERE recording=? AND EXISTS
      (SELECT 1 FROM recordings r JOIN meetings m ON m.id=r.meeting WHERE r.id=? AND m.id=? AND m.workspace=?)
      AND EXISTS (SELECT 1 FROM transcript_revisions WHERE transcript=transcripts.id AND id=?)`,
      [revision,recording,recording,id,this.workspace,revision]).changes) throw new Error("文字起こしの版を確認してください。");
  }

  correct(edit: LibraryRequests["correctLine"]["params"]) {
    const {recording,revision,ordinal,text} = edit;
    if (!Number.isSafeInteger(ordinal) || typeof text !== "string" || !text.trim() || text.includes("\0")) throw new Error("訂正内容を確認してください。");
    if (text.length > linePageCharacters * 2 || Array.from(text).length > linePageCharacters) {
      throw new Error("訂正は4,096文字以内で入力してください。");
    }
    this.db.transaction(() => {
      const next = crypto.randomUUID();
      if (!this.db.run<[string,number|null,InputId<"recording">,string,number]>(`INSERT INTO transcript_revisions SELECT ?,t.id,? FROM transcripts t JOIN transcript_segments s
        ON s.revision=t.current_revision WHERE t.recording=? AND s.revision=? AND s.ordinal=?`,
        [next,Date.now(),recording,revision,ordinal]).changes) throw new Error("現在の版の発話を選択してください。");
      this.db.run<[string,number,string,string]>(`INSERT INTO transcript_segments SELECT lower(hex(randomblob(16))),?,ordinal,source,start_ms,end_ms,
        CASE WHEN ordinal=? THEN ? ELSE text END FROM transcript_segments WHERE revision=?`, [next,ordinal,text,revision]);
      this.db.run<[string,string]>("INSERT INTO live_revisions(revision) SELECT ? FROM live_revisions WHERE revision=?", [next,revision]);
      this.restore({...edit,revision:next});
    })();
  }

  transcript(id: string, recording?:string) {
    return this.db.query<Utterance & {recording:string; created:number}, [string,string,string|null]>(`
      SELECT r.id recording,coalesce(r.started,r.created) created,s.source,s.start_ms startMs,s.end_ms endMs,s.text
      FROM meetings m JOIN recordings r ON m.id=r.meeting JOIN transcripts t ON r.id=t.recording
      JOIN transcript_segments s ON s.revision=t.current_revision WHERE m.workspace=? AND m.id=?
      AND (?3 IS NULL OR r.id=?3) ORDER BY created,r.rowid,s.ordinal`).all(this.workspace,id,recording ?? null);
  }
}
