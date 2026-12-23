import type { Store } from "../storage/store";
import { content, dates, elapsedFilters, elapsedRange, indexedSearchPage, pagination, string, term, text, tool, type Args } from "./tool-input";

export const imageReads=[
  tool("query_screenshots","Search visible screenshots by caption and OCR text. Elapsed time requires a meeting. Follow next_cursor.",
    {query:text,meeting_id:text,project_id:text,...elapsedFilters,...dates,...pagination},[]),
  tool("get_screenshots","Read visible screenshots and their OCR in request order. Set include_images false for text only.",
    {screenshot_ids:{type:"array",items:text,minItems:1,maxItems:10,uniqueItems:true},include_images:{type:"boolean"}},["screenshot_ids"]),
];

export async function queryScreenshots(store: Pick<Store,"published"|"workspace"|"searchIndex">, args: Args, signal: AbortSignal) {
  const meeting=term(args.meeting_id), query=term(args.query);
  const {elapsedFrom, elapsedUntil} = elapsedRange(args);
  if (!meeting && (elapsedFrom!==undefined || elapsedUntil!==undefined)) throw new Error("Invalid range");
  if (meeting) store.published.meeting(meeting);
  const {limit,finish,...page}=indexedSearchPage("query_screenshots",store.workspace,args,20,store.searchIndex);
  const rows = await store.published.searchImages({...page, limit: limit+1, meeting, project: term(args.project_id), elapsedFrom, elapsedUntil}, query, signal);
  return content({workspace:{id:store.workspace,name:"Personal"},search_scope:query ? "device_retained_text" : undefined,
    screenshots:rows.slice(0,limit),next_cursor:finish(rows.length>limit)});
}

export function getScreenshots(store: Pick<Store,"published"|"imageBytes">, args: Args) {
  const {screenshot_ids:ids,include_images:images=true}=args;
  if (!Array.isArray(ids) || !ids.length || ids.length>10 || new Set(ids).size!==ids.length || typeof images!=="boolean") throw new Error("Invalid images");
  const screenshots=[],errors=[],attachments=[];
  let bytes=0;
  for (const value of ids) {
    const shot=string(value);
    if (!shot.trim()) throw new Error("Missing screenshot ID");
    const [row]=store.published.images({shot,limit:1,offset:0});
    if (!row) { errors.push({screenshot_id:shot,code:"not_found"}); continue; }
    screenshots.push(row);
    if (images) {
      const jpeg=store.imageBytes(row.meeting_id,shot);
      bytes+=jpeg.byteLength;
      if (bytes>5_750_000) return {isError:true,content:[{type:"text",text:"Request fewer images or use include_images: false."}]};
      attachments.push({type:"image",mimeType:row.mime_type,data:Buffer.from(jpeg).toString("base64")});
    }
  }
  return {content:[...content({screenshots,errors}).content,...attachments]};
}
