import { open } from "node:fs/promises";
import { fileIdentity, removeUnchanged, unchanged, withSummaryImages, type WriteImage } from "./summary-attachments";
import { dirname, isAbsolute, join } from "node:path";
import type { ExportRequests } from "../contract/library";
import { screenshotFormatNames, screenshotFormats, type ScreenshotFormat } from "../contract/screenshot-format";

export async function copySummary(helper: string, {html, markdown}: Required<ExportRequests["copySummary"]["params"]>) {
  if (typeof html!=="string" || typeof markdown!=="string" || !markdown.trim() || html.length>8_000_000) {
    throw new Error("コピーする要約の内容または長さを確認してください。");
  }
  const child=Bun.spawn([helper,"copy-summary"],{stdin:new TextEncoder().encode(JSON.stringify({html,markdown})),
    stdout:"ignore",stderr:"ignore",signal:AbortSignal.timeout(5000)});
  if (await child.exited!==0) throw new Error("要約をコピーできませんでした。");
}

export type MarkdownProducer=(write:WriteImage)=>Promise<string>;

export type ExportFile = {
  title: string;
  format: ExportRequests["saveExport"]["params"]["format"] | ScreenshotFormat;
} & ({data:string|Uint8Array} | {data:MarkdownProducer; validate:()=>void});

const extensions: Record<ExportFile["format"], string> = {markdown: "md", text: "txt", srt: "srt",
  ...Object.fromEntries(screenshotFormatNames.map(name => [name, screenshotFormats[name].extension])) as Record<ScreenshotFormat, string>};

export function exportDirectory(selection: string[]) {
  if (!selection.length || (selection.length===1 && !selection[0])) return;
  if (selection.length!==1 || !isAbsolute(selection[0]!)) throw new Error("保存先を一つ選択してください。");
  return selection[0];
}

export function exportName(title:string) {
  return Array.from(title.replace(/[\p{Cc}/:\\]/gu,"_").trim().replace(/^\.+/,"")).slice(0,56).join("") || "Dahlia";
}

export async function writeExport(selection: string[], prepare: (directory:string) => ExportFile | Promise<ExportFile>) {
  const directory=exportDirectory(selection);
  if (!directory) return;
  const output=await prepare(directory);
  const {title,format,data}=output;
  const extension = extensions[format];
  if (typeof extension!=="string") throw new Error("書き出し形式を選択してください。");
  const path = join(directory,`${exportName(title)}.${extension}`);
  if (!await writeExclusive(path,data,()=>{
    if ("validate" in output) output.validate();
    return path;
  })) throw new Error("同名のファイルがあります。別のフォルダを選択してください。");
  return path;
}

// Reserve the name before producing attachments. Keep their rollback scope until registration succeeds.
export async function writeExclusive<T>(path:string,data:ExportFile["data"],register:(file:{path:string;identity:string})=>T) {
  const file=await open(path,"wx",0o600).catch(error=>{
    if (error.code!=="EEXIST") throw error;
  });
  if (!file) return;
  const publish=async(produce:()=>string|Uint8Array|Promise<string>,verifyImages?:()=>Promise<void>)=>{
    let identity="";
    let content:string|Uint8Array="";
    const receipt=()=>({path,identity,size:Buffer.byteLength(content),hash:Bun.SHA256.hash(content,"hex")});
    async function requireFile() {
      if (!await unchanged(receipt())) throw new Error("保存先が変わりました。要約を開き直してください。");
    }
    try {
      try {
        identity=fileIdentity(await file.stat({bigint:true}));
        const prepared=await produce();
        // The empty reservation is visible while the attachment producer is queued or writing.
        if (typeof data==="function") await requireFile();
        content=prepared;
        try { await file.writeFile(content); }
        catch (error) {
          content=Buffer.from(content).subarray(0,(await file.stat()).size);
          throw error;
        }
      } finally {await file.close();}
      await verifyImages?.();
      if (path.endsWith(".md")) await requireFile();
      return {result:register({path,identity})};
    } catch (error) {
      await removeUnchanged(receipt());
      throw error;
    }
  };
  if (typeof data==="function") return withSummaryImages(dirname(path),(write,verify)=>publish(()=>data(write),verify));
  return publish(()=>data);
}
