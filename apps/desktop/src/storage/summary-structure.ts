import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { readSummaryDocument, type SummaryDocument } from "../contract/summary-document";
import { summaryMarkdown } from "./summary-markdown";

export function detachSummaryImages(db:Database,meeting:string,ids:ReadonlySet<string>) {
  const versions=db.query<{id:string}, [InputId<"meeting">]>(`SELECT v.id FROM document_versions v JOIN summary_documents s ON s.document=v.id
    WHERE v.meeting=? AND v.kind='summary'`).all(meeting);
  for (const version of versions) {
    const document=savedStructure(db,version.id)!;
    if (!summaryImages(document).some(block=>ids.has(block.screenshot_id))) continue;
    for (const section of document.sections) {
      section.blocks=section.blocks.map(block=>block.type==="image" && ids.has(block.screenshot_id)
        ? {type:"paragraph",id:block.id,content:block.content} : block);
    }
    db.run<[string,string]>("UPDATE summary_documents SET payload=? WHERE document=?",[JSON.stringify(document),version.id]);
    db.run<[string,string]>("UPDATE document_versions SET body=? WHERE id=?",[summaryMarkdown(document),version.id]);
    db.run<[string,string|null,InputId<"meeting">,string]>("UPDATE documents SET current=?,change_token=? WHERE meeting=? AND kind='summary' AND current=?",[version.id,crypto.randomUUID(),meeting,version.id]);
  }
}

export function summaryImages(document: SummaryDocument) {
  return document.sections.flatMap(section => section.blocks.filter(block => block.type === "image"));
}

export function savedStructure(db: Database, version: string) {
  const row = db.query<{payload:string}, [string]>("SELECT payload FROM summary_documents WHERE document=?").get(version);
  if (row) return readSummaryDocument(JSON.parse(row.payload));
}

export function checkSummaryImages(db: Database, meeting: string, document: SummaryDocument, visible = true) {
  const lookup = db.query<{id:string}, [InputId<"meeting">,string,number]>(`SELECT s.id FROM screenshots s
    LEFT JOIN shot_info info ON info.shot=s.id WHERE s.meeting=? AND s.id=? AND (?=0 OR coalesce(info.hidden,0)=0)`);
  for (const block of summaryImages(document)) {
    const id = block.screenshot_id;
    const image = lookup.get(meeting, id, Number(visible)) ?? lookup.get(meeting, id.toLowerCase(), Number(visible));
    if (!image) throw new Error("Unavailable screenshot");
    block.screenshot_id = image.id;
  }
}
