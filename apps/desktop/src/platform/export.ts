import { writeFile } from "node:fs/promises";
import { isAbsolute, join } from "node:path";
import type { ExportRequests } from "../contract/library";

export async function copySummary(helper: string, {html, markdown}: Required<ExportRequests["copySummary"]["params"]>) {
  if (typeof html!=="string" || typeof markdown!=="string" || !markdown.trim() || html.length>8_000_000) {
    throw new Error("コピーする要約の内容または長さを確認してください。");
  }
  const child=Bun.spawn([helper,"copy-summary"],{stdin:new TextEncoder().encode(JSON.stringify({html,markdown})),
    stdout:"ignore",stderr:"ignore",signal:AbortSignal.timeout(5000)});
  if (await child.exited!==0) throw new Error("要約をコピーできませんでした。");
}

export type ExportFile = {
  title: string;
  format: ExportRequests["saveExport"]["params"]["format"] | "jpeg" | "png";
  data: string | Uint8Array;
};

export function exportDirectory(selection: string[]) {
  if (!selection.length || (selection.length===1 && !selection[0])) return;
  if (selection.length!==1 || !isAbsolute(selection[0]!)) throw new Error("保存先を一つ選択してください。");
  return selection[0];
}

export function exportName(title:string) {
  return Array.from(title.replace(/[\p{Cc}/:\\]/gu,"_").trim().replace(/^\.+/,"")).slice(0,56).join("") || "Dahlia";
}

export async function writeExport(selection: string[], prepare: () => ExportFile | Promise<ExportFile>) {
  const directory=exportDirectory(selection);
  if (!directory) return;
  const {title, format, data} = await prepare();
  const extension = {markdown:"md",text:"txt",srt:"srt",jpeg:"jpg",png:"png"}[format];
  if (typeof extension!=="string") throw new Error("書き出し形式を選択してください。");
  const path = join(directory,`${exportName(title)}.${extension}`);
  try { await writeFile(path,data,{flag:"wx",mode:0o600}); }
  catch (error) {
    if ((error as NodeJS.ErrnoException).code==="EEXIST") throw new Error("同名のファイルがあります。別のフォルダを選択してください。");
    throw error;
  }
  return path;
}
