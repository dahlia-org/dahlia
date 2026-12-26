import type { Store } from "../storage/store";
import type { Media } from "../platform/media";
import { imageFormat, screenshotFormats } from "../contract/screenshot-format";
import { content, dates, elapsedFilters, elapsedRange, indexedSearchPage, pagination, string, term, text, tool, type Args } from "./tool-input";

export const imageReads=[
  tool("query_screenshots","Search visible screenshots by caption and OCR text. Elapsed time requires a meeting. Follow next_cursor.",
    {query:text,meeting_id:text,project_id:text,...elapsedFilters,...dates,...pagination},[]),
  tool("get_screenshots","Read visible screenshots and their OCR in request order. Set include_images false for text only. Large images return a JPEG preview marked is_preview with original_mime_type.",
    {screenshot_ids:{type:"array",items:text,minItems:1,maxItems:10,uniqueItems:true},include_images:{type:"boolean"}},["screenshot_ids"]),
];

export async function queryScreenshots(store: Pick<Store,"published"|"workspace"|"searchIndex">, args: Args, signal: AbortSignal) {
  const meeting=term(args.meeting_id), query=term(args.query);
  const {elapsedFrom, elapsedUntil} = elapsedRange(args);
  if (!meeting && (elapsedFrom!==undefined || elapsedUntil!==undefined)) throw new Error("Invalid range");
  if (meeting) store.published.requireVisibleMeeting(meeting);
  const {limit,finish,...page}=indexedSearchPage("query_screenshots",store.workspace,args,20,store.searchIndex);
  const rows = await store.published.searchImages({...page, limit: limit+1, meeting, project: term(args.project_id), elapsedFrom, elapsedUntil}, query, signal);
  return content({workspace:{id:store.workspace,name:"Personal"},search_scope:query ? "device_retained_text" : undefined,
    screenshots:rows.slice(0,limit),next_cursor:finish(rows.length>limit)});
}

export async function getScreenshots(store: Pick<Store,"published"|"imageBytes">, args: Args, signal:AbortSignal, preview?:Media["preview"]) {
  const legacy=Object.hasOwn(args,"screenshot_id");
  const ids=legacy ? [args.screenshot_id] : args.screenshot_ids;
  const {include_images:includeImages=true}=args;
  const images=legacy ? true : includeImages;
  if (!Array.isArray(ids) || !ids.length || ids.length>10 || new Set(ids).size!==ids.length || typeof images!=="boolean") throw new Error("Invalid images");
  const meeting=legacy ? store.published.requireVisibleMeeting(string(args.meeting_id)) : undefined;
  const screenshots=[],errors=[],attachments=[];
  const originals:{shot:string;meeting:string;digest:string}[]=[];
  let converted=false;
  let bytes=0;
  for (const value of ids) {
    signal.throwIfAborted();
    const shot=string(value);
    if (!shot.trim()) throw new Error("Missing screenshot ID");
    const [row]=store.published.images({meeting,shot,limit:1,offset:0});
    if (!row) {
      if (legacy) throw new Error("Screenshot not found");
      errors.push({screenshot_id:shot,code:"not_found"}); continue;
    }
    let imageMime=row.mime_type, isPreview=false;
    if (images) {
      let image=store.imageBytes(row.meeting_id,shot);
      if (preview) originals.push({shot,meeting:row.meeting_id,digest:Bun.SHA256.hash(image,"hex")});
      if (image.byteLength>5_750_000) {
        if (!preview) throw new Error("Screenshot is too large; use include_images: false.");
        image=Buffer.from(await preview(image,signal),"base64");
        signal.throwIfAborted();
        imageMime=screenshotFormats[imageFormat(image)].mime;
        if (imageMime!=="image/jpeg" || image.byteLength>5_750_000) throw new Error("Invalid screenshot preview");
        isPreview=true;
        converted=true;
      }
      bytes+=image.byteLength;
      if (bytes>5_750_000) return {isError:true,content:[{type:"text",text:"Request fewer images or use include_images: false."}]};
      attachments.push({type:"image",mimeType:imageMime,data:Buffer.from(image).toString("base64")});
    }
    screenshots.push({...row,...isPreview && {mime_type:imageMime,original_mime_type:row.mime_type,is_preview:true}});
  }
  if (converted) for (const original of originals) {
    if (!store.published.images({meeting:original.meeting,shot:original.shot,limit:1,offset:0}).length ||
        original.digest!==Bun.SHA256.hash(store.imageBytes(original.meeting,original.shot),"hex")) throw new Error("Screenshot changed; request it again.");
  }
  const metadata=content({screenshots,errors}).content;
  return {content:legacy ? [...attachments,...converted ? metadata : []] : [...metadata,...attachments]};
}
