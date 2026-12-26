import type { InputId } from "../contract/ids";
import { decodeLabels } from "./meeting-labels";
import type { Database } from "bun:sqlite";
import { readSummaryDocument } from "../contract/summary-document";
import { summaryMarkdown } from "./summary-markdown";
import { checkSummaryImages, summaryImages } from "./summary-structure";

type BackupRow = Record<string, string | number | Uint8Array | null>;

export function restoreLabels(row: BackupRow) {
  if (typeof row.description !== "string" || typeof row.tags !== "string") throw new Error("会議情報を確認してください。");
  const labels = decodeLabels(row.tags,row.description);
  row.description = labels.description;
  row.tags = JSON.stringify(labels.tags);
}

export function restoreStructure(db: Database, row: BackupRow, remap: (value:unknown) => string | null) {
  if (typeof row.document!=="string") throw new Error("復元元の版を確認してください。");
  const version = db.query<{meeting:InputId<"meeting">; body:string}, [string]>("SELECT meeting,body FROM document_versions WHERE id=? AND kind='summary'").get(remap(row.document)!);
  if (!version || typeof row.payload !== "string") throw new Error("復元元の版を確認してください。");
  const document = readSummaryDocument(JSON.parse(row.payload));
  if (summaryMarkdown(document) !== version.body) throw new Error("復元元の本文が異なります。");
  for (const block of summaryImages(document)) block.screenshot_id = remap(block.screenshot_id)!;
  checkSummaryImages(db, version.meeting, document, false);
  row.payload = JSON.stringify(document);
}
