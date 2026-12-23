import type { Database } from "bun:sqlite";
import { checkedLabels, type LabelEdit, type SavedLabels } from "../contract/meeting-labels";

export function readLabels(db: Database, id: string): SavedLabels | undefined {
  const row = db.query<{description:string; tags:string; revision:string}, [string]>(
    "SELECT description,tags,revision FROM meeting_labels WHERE meeting=?").get(id);
  if (!row) return;
  return {...checkedLabels(row.description, JSON.parse(row.tags)), revision:row.revision};
}

export function saveLabels(db: Database, id: string, edit: LabelEdit) {
  const current = readLabels(db, id);
  if (!edit || (current?.revision ?? null) !== edit.expected) throw new Error("会議情報が変更されました。再読み込みしてください。");
  const {description, tags} = checkedLabels(edit.description, edit.tags);
  const encoded = JSON.stringify(tags);
  if ((current?.description ?? "") === description && JSON.stringify(current?.tags ?? []) === encoded) return;
  db.run(`INSERT INTO meeting_labels(meeting,description,tags,revision) VALUES (?,?,?,?) ON CONFLICT(meeting) DO UPDATE SET
    description=excluded.description,tags=excluded.tags,revision=excluded.revision`, [id, description, encoded, crypto.randomUUID()]);
}
