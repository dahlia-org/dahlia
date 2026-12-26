import { storageId, type InputId, type MeetingId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { checkedLabels, type LabelEdit, type SavedLabels } from "../contract/meeting-labels";

export function decodeLabels(tags: string, description = "") {
  return checkedLabels(description, JSON.parse(tags));
}

// A damaged tag list must not hide other search matches. Edits and restore still use decodeLabels.
export function searchableLabels(raw:string, description="") {
  try { return decodeLabels(raw,description); }
  catch { return checkedLabels(description,[]); }
}

export function readLabels(db: Database, id: InputId<"meeting">): SavedLabels | undefined {
  const row = db.query<{description:string; tags:string; revision:string}, [MeetingId]>(
    "SELECT description,tags,revision FROM meeting_labels WHERE meeting=?").get(storageId("meeting",id));
  if (!row) return;
  return {...decodeLabels(row.tags,row.description), revision:row.revision};
}

export function saveLabels(db: Database, id: string, edit: LabelEdit) {
  const current = readLabels(db, id);
  if (!edit || (current?.revision ?? null) !== edit.expected) throw new Error("会議情報が変更されました。再読み込みしてください。");
  const {description, tags} = checkedLabels(edit.description, edit.tags);
  const encoded = JSON.stringify(tags);
  if ((current?.description ?? "") === description && JSON.stringify(current?.tags ?? []) === encoded) return;
  db.run<[string,string,string,string]>(`INSERT INTO meeting_labels(meeting,description,tags,revision) VALUES (?,?,?,?) ON CONFLICT(meeting) DO UPDATE SET
    description=excluded.description,tags=excluded.tags,revision=excluded.revision`, [id, description, encoded, crypto.randomUUID()]);
}
