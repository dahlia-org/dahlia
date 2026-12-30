import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { readSummaryDocument, summaryByteLimit, type SummaryDocument } from "../contract/summary-document";
import { imageEdits, rewriteSummaryLinks, type ImageResolver } from "./summary-links";
import { summaryFromMarkdown, summaryMarkdown } from "./summary-markdown";

export function detachSummaryImages(db:Database,meeting:string,ids:ReadonlySet<string>) {
  const versions=db.query<{id:string;title:string}, [InputId<"meeting">]>(`SELECT v.id,m.title FROM document_versions v JOIN meetings m ON m.id=v.meeting LEFT JOIN summary_documents s ON s.document=v.id
    WHERE v.meeting=? AND v.kind='summary' AND (s.document IS NOT NULL OR instr(v.body,'![')>0)`).all(meeting);
  const resolve:ImageResolver=id=>ids.has(id) ? undefined : null;
  const unlink:ImageResolver=id=>ids.has(id) ? "<>" : null;
  const read=db.query<{body:string},[string]>("SELECT body FROM document_versions WHERE id=?");
  for (const version of versions) {
    let document=savedStructure(db,version.id);
    const original=read.get(version.id)!.body;
    let body:string;
    if (document) {
      detach(document,resolve,ids);
      // If escaped alt text won't fit, keep the original label and clear only its destination.
      if (Buffer.byteLength(JSON.stringify(document))>summaryByteLimit) {
        document=savedStructure(db,version.id)!;
        detach(document,unlink,ids);
      }
      readSummaryDocument(document);
      body=summaryMarkdown(document);
      if (body!==original) db.run<[string,string]>("UPDATE summary_documents SET payload=? WHERE document=?",[JSON.stringify(document),version.id]);
    } else {
      body=rewriteSummaryLinks(original,resolve);
      if (body!==original && !fits(version,body) && fits(version,original)) body=rewriteSummaryLinks(original,unlink);
    }
    if (body===original) continue;
    db.run<[string,string]>("UPDATE document_versions SET body=? WHERE id=?",[body,version.id]);
    db.run<[string,string|null,InputId<"meeting">,string]>("UPDATE documents SET current=?,change_token=? WHERE meeting=? AND kind='summary' AND current=?",[version.id,crypto.randomUUID(),meeting,version.id]);
  }
}

function detach(document:SummaryDocument,resolve:ImageResolver,ids:ReadonlySet<string>) {
  editInlineImages(document,resolve);
  for (const section of document.sections) {
    section.blocks=section.blocks.map(block=>block.type==="image" && ids.has(block.screenshot_id)
      ? {type:"paragraph",id:block.id,content:block.content} : block);
  }
}

function fits({id,title}:{id:string;title:string},body:string) {
  return Buffer.byteLength(body)<=summaryByteLimit &&
    Buffer.byteLength(JSON.stringify(summaryFromMarkdown(id,title,body)))<=summaryByteLimit;
}

// Parse the real Markdown, including indentation, quotes and tables. A second render
// marks editable characters with NUL (forbidden in stored text) at the same offsets.
export function editInlineImages(document:SummaryDocument,resolve:ImageResolver) {
  const edits=new Map(imageEdits(summaryMarkdown(document,true),resolve).map(edit=>[edit.from,edit]));
  if (!edits.size) return;
  const fields:(()=>void)[]=[];
  let marked:string,offset=0,skipUntil=0;
  function field<K extends string>(object:Record<K,string>,key:K,table=false) {
    const original=object[key];
    // Leave the characters that the table and quote serializers transform intact.
    object[key]=original.replace(/[^|\r\n]/g,"\0");
    fields.push(()=>{
      let start=0,result="";
      for (let i=0;i<original.length;i++) {
        if (object[key][i]!=="\0") continue;
        const index=marked.indexOf("\0",offset);
        offset=index+1;
        const edit=edits.get(index);
        if (edit) {
          // tableRow escapes the pipe when it serializes the cell.
          result+=original.slice(start,i)+(table ? edit.text.replaceAll("\\|","|") : edit.text);
          skipUntil=edit.to;
        }
        if (index<skipUntil) start=i+1;
      }
      object[key]=result+original.slice(start);
    });
  }
  for (const section of document.sections) {
    field(section,"heading");
    for (const block of section.blocks) {
      if (block.type==="code") continue;
      if ("content" in block) field(block.content,"text");
      else if ("items" in block) block.items.forEach(item=>field(item,"text"));
      else [block.headers,...block.rows].forEach(row=>row.forEach(cell=>field(cell,"text",true)));
    }
  }
  for (const item of document.action_items ?? []) {
    field(item,"title");
    field(item,"assignee");
  }
  marked=summaryMarkdown(document,true);
  fields.forEach(apply=>apply());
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
