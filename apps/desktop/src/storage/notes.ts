import type { Database } from "bun:sqlite";
import type { NoteCopy, NoteCopyResult } from "../contract/library";
import { DocumentCore, documentStateLimit, documentTextLimit } from "../../lib/documents/core";

export const meetingId = /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/;

export function verifyNote(checkpoint:string, text:string) {
  if (!checkpoint || typeof checkpoint!=="string" || checkpoint.length>Math.ceil(documentStateLimit/3)*4) {
    throw new Error("メモの保存形式を確認してください。");
  }
  const core = new DocumentCore(checkpoint);
  try {
    core.validate();
    if (core.projection().text!==text) throw new Error("メモの本文が一致しません。");
  } finally { core.destroy(); }
}

export function restoreNoteCopy(db: Database, workspace: string, request: NoteCopy): NoteCopyResult {
  if (request.workspace !== workspace) throw new Error("保存先が異なります。");
  const {id, title, note, checkpoint} = request.copy;
  if (typeof id !== "string" || !meetingId.test(id) || typeof title !== "string" || typeof note !== "string" ||
      note.length > documentTextLimit || (!title.trim() && !note.trim())) throw new Error("タイトルまたはメモを確認してください。");
  if (checkpoint !== undefined) {
    try { verifyNote(checkpoint, note); }
    catch { return {status: "invalidFormat"}; }
  }
  const name = title.trim() || "新しいミーティング";
  return db.transaction((): NoteCopyResult => {
    const inserted = db.run<[string,string,string,number,string]>(`INSERT INTO meetings(id,workspace,title,created,note) VALUES (?,?,?,?,?)
      ON CONFLICT(id) DO NOTHING`, [id, workspace, name, Date.now(), note]);
    if (!inserted.changes) {
      const same = db.query<{"1":number}, [string,string,string,string,string|null]>(`SELECT 1 FROM meetings m LEFT JOIN meeting_notes n ON n.meeting=m.id
        LEFT JOIN meeting_info i ON i.meeting=m.id WHERE m.id=? AND m.workspace=? AND m.title=? AND m.note=?
        AND n.checkpoint IS ? AND coalesce(i.trashed,0)=0`).get(id, workspace, name, note, checkpoint ?? null);
      if (!same) return {status: "conflict"};
    } else if (checkpoint !== undefined) {
      db.run<[string,string]>("INSERT INTO meeting_notes(meeting,checkpoint) VALUES (?,?)", [id, checkpoint]);
    }
    return {status: "saved", id};
  })();
}
