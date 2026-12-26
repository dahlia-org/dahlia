import type { InputId } from "../contract/ids";
import { canvasData } from "../contract/canvas";
import { searchableLabels } from "./meeting-labels";
import type { Database } from "bun:sqlite";
import type { SearchField } from "../contract/search";
import type { DocumentKind } from "./search-schema";

export type IndexedField = Exclude<SearchField, "transcript" | "image"> | "name" | "ocr" | "caption";
type Fields = Partial<Record<IndexedField, string | null>>;

export function meetingFields(db: Database, id: string, published: boolean) {
  const fields = db.query<Fields & {description:string|null; tags:string|null}, [InputId<"meeting">,number]>(`SELECT m.title,c.title event,
    labels.description,labels.tags,
    (SELECT body FROM documents d JOIN document_versions v ON v.id=d.current WHERE d.meeting=?1 AND d.kind='summary') summary,
    CASE WHEN ?2 THEN m.note END note, CASE WHEN ?2 THEN i.participants END participants,
    CASE WHEN ?2 THEN (SELECT body FROM documents d JOIN document_versions v ON v.id=d.current WHERE d.meeting=?1 AND d.kind='canvas') END canvas
    FROM meetings m LEFT JOIN meeting_info i ON i.meeting=m.id LEFT JOIN calendar_links c ON c.meeting=m.id
    LEFT JOIN meeting_labels labels ON labels.meeting=m.id WHERE m.id=?1`)
    .get(id, Number(!published));
  if (!fields) return;
  const {description, tags, ...result} = fields;
  if (result.canvas!=null) canvasData(result.canvas);
  if (tags !== null) result.labels = [description, ...searchableLabels(tags).tags].filter(Boolean).join("\n");
  return result;
}

export function indexSource(db: Database, kind: DocumentKind, target: string) {
  if (kind === "meeting") return meetingFields(db, target, false);
  if (kind === "project") return db.query<Fields, [string]>("SELECT name FROM projects WHERE id=?").get(target);
  return db.query<Fields, [string]>(`SELECT a.caption,e.recognized_text ocr FROM screenshots s
    LEFT JOIN shot_info a ON a.shot=s.id LEFT JOIN shot_edits e ON e.shot=s.id
    WHERE s.id=? AND coalesce(a.hidden,0)=0`).get(target);
}
