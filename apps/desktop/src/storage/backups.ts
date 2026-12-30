import type { InputId } from "../contract/ids";
import { canvasData } from "../contract/canvas";
import { readCrop } from "./image-analysis";
import { Database } from "bun:sqlite";
import { lstatSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, renameSync, rmSync, writeFileSync } from "node:fs";
import { join } from "node:path";
import { backupGeneration as generation, backupProjectConflict, type BackupContents } from "../contract/backups";
import { readAttendees } from "../contract/calendar-attendees";
import { checkedAppearance } from "../contract/project-appearance";
import { backupDigest, copySnapshot } from "./backup-copy";
import { restoreLabels, restoreStructure, restoreSummaryLinks } from "./summary-backup";

export const previousCalendar = "meeting,event,series,start,end,url,title,participants";
export const tables = [
  ["meetings","id,title,created,note,project_id", "workspace=?1"],
  ["meeting_notes","meeting,checkpoint"],
  ["projects","id,name,instructions", "workspace=?1"],
  ["project_appearances","project,icon,color", "project IN (SELECT id FROM snapshot.projects)"],
  ["meeting_info","meeting,favorite,trashed,participants"],
  ["calendar_links",`${previousCalendar},attendees`],
  ["recordings","id,meeting,created,started,ended,status,source"],
  ["transcripts","id,recording,current_revision", "recording IN (SELECT id FROM snapshot.recordings)"],
  ["transcript_revisions","id,transcript,created", "transcript IN (SELECT id FROM snapshot.transcripts)"],
  ["live_revisions","revision", "revision IN (SELECT id FROM snapshot.transcript_revisions)"],
  ["transcript_segments","id,revision,ordinal,source,start_ms,end_ms,text", "revision IN (SELECT id FROM snapshot.transcript_revisions)"],
  ["document_versions","id,meeting,kind,body,created,origin"],
  ["documents","meeting,kind,current"],
  ["summary_generations","document,provider,model,detail,language", "document IN (SELECT id FROM snapshot.document_versions)"],
  ["summary_efforts","document,thinking", "document IN (SELECT document FROM snapshot.summary_generations)"],
  ["summary_requests","document,provider,model,thinking,images,described,failed,timed_out", "document IN (SELECT document FROM snapshot.summary_generations)"],
  ["summary_sources","document,revision", "document IN (SELECT document FROM snapshot.summary_generations)"],
  ["screenshots","id,meeting,created,jpeg,recording,offset_ms"],
  ["shot_info","shot,caption,hidden", "shot IN (SELECT id FROM snapshot.screenshots)"],
  ["meeting_labels","meeting,description,tags,revision"],
  ["summary_documents","document,payload", "document IN (SELECT id FROM snapshot.document_versions)"],
  ["shot_edits","shot,version,crop,jpeg,recognized_text", "shot IN (SELECT id FROM snapshot.screenshots)"],
  ["shot_analysis","shot,provider,model,local_text,generated_caption,model_text", "shot IN (SELECT id FROM snapshot.screenshots)"],
] as const;

export function restoreStatement(table:string,columns:string) {
  const fields = columns.split(",");
  if (table==="meetings" || table==="projects") fields.push("workspace");
  const conflict = table==="calendar_links" ? " ON CONFLICT(event,start) DO NOTHING" : "";
  const sql = `INSERT INTO ${table}(${fields.join(",")}) VALUES (${fields.map(()=>"?").join(",")})${conflict}`;
  return {fields,sql};
}

type BackupValue = string | number | Uint8Array | null;
type Column = {name:string; type:string; notnull:number};

function accepts(column:Column, value:BackupValue) {
  if (value===null) return !column.notnull;
  switch (column.type) {
    case "TEXT": return typeof value==="string";
    case "INTEGER": return typeof value==="number" && Number.isInteger(value);
    case "REAL": return typeof value==="number";
    case "BLOB": return value instanceof Uint8Array;
    default: return false;
  }
}

const identifiers = new Set(["id","meeting","project","project_id","recording","transcript","revision","current_revision","current","shot","document"]);
const invalid=()=>new Error("バックアップを検証できませんでした。");

async function openSnapshot(directory:string,id:string|undefined,check:()=>void,expectedIdentity?:string) {
  const path=join(directory,"database.sqlite");
  const index=join(directory,"manifest.json");
  if (!lstatSync(index).isFile() || lstatSync(index).size>65536 || !lstatSync(path).isFile()) throw invalid();
  const manifest=JSON.parse(readFileSync(index,"utf8"));
  const identity=JSON.stringify([manifest?.format,manifest?.sha256]);
  if (!manifest || ![1,2,3,4,5,6,7,8,9,10,11,12].includes(manifest.format) || typeof manifest.id!=="string" || !generation.test(manifest.id)
    || (id!==undefined && manifest.id!==id) || (expectedIdentity!==undefined && identity!==expectedIdentity)
    || manifest.sha256!==await backupDigest(path,check)) throw invalid();
  check();
  const source=new Database(path,{readonly:true});
  try {
    source.exec("PRAGMA trusted_schema=OFF");
    const layout = tables.map(([name,columns]): [string,string] => {
      if (name==="meetings" && manifest.format<12) return [name,"id,title,created,note"];
      if (name==="calendar_links" && manifest.format<10) return [name,previousCalendar];
      return [name,columns];
    });
    if (manifest.format<12) layout.push(["meeting_projects","meeting,project"]);
    const included=layout.filter(([name])=>{
      if (name==="project_appearances") return manifest.format>=11;
      if (name==="meeting_labels" || name==="summary_documents") return manifest.format>=9;
      if (name==="shot_edits") return manifest.format>=2;
      if (name==="shot_analysis") return manifest.format>=8;
      if (name==="summary_requests") return manifest.format>=7;
      if (name==="summary_efforts") return manifest.format>=6;
      if (name.startsWith("summary_")) return manifest.format>=3;
      if (name==="live_revisions") return manifest.format>=4;
      if (name==="meeting_notes") return manifest.format>=5;
      return true;
    });
    const actual=source.query<{name:string;type:string}, []>("SELECT name,type FROM sqlite_schema").all();
    if (included.some(([name])=>!actual.some(item=>item.name===name))) throw invalid();
    for (const {name,type} of actual) {
      const columns=layout.find(([table])=>table===name)?.[1];
      if (type!=="table" || !columns) throw invalid();
      const fields=source.query<{name:string},[]>(`PRAGMA main.table_xinfo(${name})`).all();
      if (fields.map(field=>field.name).join(",")!==columns) throw invalid();
    }
    if (source.query<{quick_check:string},[]>("PRAGMA quick_check(1)").get()?.quick_check!=="ok") throw invalid();
    const projectConflict = manifest.format < 12 && !!source.query<{meeting:InputId<"meeting">|null}, []>("SELECT meeting FROM meeting_projects GROUP BY meeting HAVING count(DISTINCT project)>1 LIMIT 1").get();
    return {source,included,projectConflict,id:manifest.id as string,identity};
  } catch (error) { source.close(); throw error; }
}

export class LocalBackups {
  private copying=false;
  get snapshotInProgress() { return this.copying; }
  private directory:string;
  private transfers:string;

  constructor(private db:Database,root:string,private workspace:string) {
    this.directory = join(root,"Backups");
    this.transfers=join(root,"BackupTransfers");
    rmSync(this.transfers,{recursive:true,force:true});
  }

  transfer() {
    mkdirSync(this.transfers,{recursive:true,mode:0o700});
    const directory=mkdtempSync(join(this.transfers,"transfer-"));
    return {directory,dispose:()=>rmSync(directory,{recursive:true,force:true})};
  }

  list() {
    mkdirSync(this.directory,{recursive:true,mode:0o700});
    return readdirSync(this.directory,{withFileTypes:true}).filter(entry=>entry.isDirectory() && generation.test(entry.name))
      .map(entry=>entry.name).sort().reverse();
  }

  async create(check:()=>void=()=>{}) {
    mkdirSync(this.directory,{recursive:true,mode:0o700});
    const staging = mkdtempSync(join(this.directory,".creating-"));
    try {
      const id=await this.writeSnapshot(staging,check);
      check();
      renameSync(staging,join(this.directory,id));
      return id;
    } finally { rmSync(staging,{recursive:true,force:true}); }
  }

  async writeSnapshot(staging:string,check:()=>void) {
    check();
    if (this.copying) throw new Error("バックアップを作成中です。");
    if (this.db.query<{"1":number}, [string]>(`SELECT 1 FROM recordings r JOIN meetings m ON m.id=r.meeting
      LEFT JOIN meeting_info i ON i.meeting=m.id
      WHERE m.workspace=? AND (r.status='recording' OR (coalesce(i.trashed,0)=0
      AND EXISTS(SELECT 1 FROM audio_segments WHERE recording=r.id)
      AND NOT EXISTS(SELECT 1 FROM transcripts WHERE recording=r.id AND current_revision IS NOT NULL)))`).get(this.workspace)) {
      throw new Error("未処理の音声があります。録音と文字起こしを完了してください。");
    }
    const id = `${Date.now()}-${crypto.randomUUID()}`;
    const path = join(staging,"database.sqlite");
    this.copying=true;
    try {
      await copySnapshot(this.db,this.workspace,tables,path,check);
    } finally { this.copying=false; }
    check();
    const sha256=await backupDigest(path,check);
    check();
    writeFileSync(join(staging,"manifest.json"),JSON.stringify({id,format:12,workspace:this.workspace,sha256}));
    return id;
  }

  async inspect(directory:string,check:()=>void,id?:string) {
    const snapshot=await openSnapshot(directory,id,check);
    try {
      const result=snapshot.source.query<BackupContents, []>(`SELECT
        (SELECT count(*) FROM meetings) AS count,
        (SELECT count(*) FROM projects) AS projects,
        (SELECT count(*) FROM screenshots) AS images,
        (SELECT count(*) FROM documents WHERE kind='summary' AND current IS NOT NULL) AS summaries,
        (SELECT count(*) FROM transcripts WHERE current_revision IS NOT NULL) AS transcripts`).get()!;
      return {id:snapshot.id,identity:snapshot.identity,projectConflict:snapshot.projectConflict,...result};
    } finally { snapshot.source.close(); }
  }

  async keep(directory:string,id:string,identity:string,check:()=>void) {
    const snapshot=await openSnapshot(directory,id,check,identity);
    snapshot.source.close();
    check();
    if (this.list().includes(id)) throw new Error("このバックアップはすでにこの Mac にあります。");
    const staging=mkdtempSync(join(directory,"verified-"));
    for (const name of ["manifest.json","database.sqlite"]) renameSync(join(directory,name),join(staging,name));
    renameSync(staging,join(this.directory,id));
  }

  async restore(id:string,check:()=>void=()=>{}) {
    if (!this.list().includes(id)) throw new Error("バックアップが見つかりません。");
    return this.restoreFrom(join(this.directory,id),id,check);
  }

  async restoreFrom(directory:string,id:string,check:()=>void,identity?:string) {
    const {source,included,projectConflict}=await openSnapshot(directory,id,check,identity);
    const replacements = new Map<string,string>();
    function remap(value:unknown) {
      if (value===null) return null;
      if (typeof value!=="string" || !value) throw new Error("参照が不正です。");
      if (!replacements.has(value)) replacements.set(value,crypto.randomUUID());
      return replacements.get(value)!;
    }
    try {
      check();
      if (projectConflict) throw new Error(backupProjectConflict);
      return this.db.transaction(()=>{
        this.db.exec("PRAGMA defer_foreign_keys=ON");
        const structured=included.some(([name])=>name==="summary_documents")
          ? source.query<{document:string},[string]>("SELECT document FROM summary_documents WHERE document=?") : undefined;
        let restored = 0;
        for (const [table,columns] of included) {
          if (table==="meeting_projects") {
            for (const row of source.query<{meeting:string;project:string}, []>("SELECT meeting,project FROM meeting_projects").iterate()) {
              if (!row.project || !row.meeting || !this.db.run<[string|null,string]>("UPDATE meetings SET project_id=? WHERE id=? AND project_id IS NULL",
                [remap(row.project),remap(row.meeting)!]).changes) throw invalid();
            }
            continue;
          }
          const {fields,sql}=restoreStatement(table,columns);
          const schema = this.db.query<Column, []>(`PRAGMA main.table_info(${table})`).all();
          const layout = columns.split(",").map(field=>schema.find(column=>column.name===field));
          const insert = this.db.query<never, BackupValue[]>(sql);
          if (insert.paramsCount!==fields.length) throw invalid();
          for (const row of source.query<Record<string,BackupValue>, []>(`SELECT ${columns} FROM ${table} ORDER BY rowid`).iterate()) {
            if (!layout.every(column=>column && accepts(column,row[column.name]))) throw invalid();
            if (table==="meetings") restored++;
            if (table==="project_appearances") checkedAppearance(row);
            if (table==="projects") row.name = `${String(row.name).slice(0,100)} (復元 ${crypto.randomUUID().slice(0,8)})`;
            if (table==="recordings" && row.status!=="interrupted") {
              if (row.status!=="recording" && row.status!=="finished" && row.status!=="legacy") throw invalid();
              row.status = "finished";
            }
            if (table==="calendar_links" && row.attendees != null) readAttendees(row.attendees);
            if (table==="shot_edits" && row.crop !== null) {
              if (typeof row.crop !== "string") throw invalid();
              readCrop(row.crop);
            }
            if (table==="document_versions" && row.kind==="canvas") {
              if (typeof row.body!=="string") throw invalid();
              canvasData(row.body);
            }
            if (table==="document_versions" && row.kind==="summary" && typeof row.body==="string" && typeof row.id==="string" && !structured?.get(row.id)) {
              row.body=restoreSummaryLinks(row.body,remap);
            }
            if (table==="meeting_labels") restoreLabels(row);
            if (table==="summary_documents") restoreStructure(this.db,row,remap);
            const values=fields.map(field=>field==="workspace" ? this.workspace : identifiers.has(field) ? remap(row[field]) : row[field]);
            insert.run(...values);
          }
        }
        if (this.db.query("PRAGMA foreign_key_check").get()) throw new Error("バックアップの参照先が不足しています。");
        return restored;
      })();
    } finally { source.close(); }
  }
}
