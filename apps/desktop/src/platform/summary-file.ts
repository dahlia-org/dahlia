import { lstat, realpath } from "node:fs/promises";
import { dirname, isAbsolute, join } from "node:path";
import { exportName, writeExclusive, type MarkdownProducer } from "./export";
import { fileIdentity } from "./summary-attachments";

export async function writeSummaryFile<T>(directory:string, title:string, body:string|MarkdownProducer,
  register:(file:{path:string;identity:string})=>T) {
  const name=`Summary-${exportName(title)}`;
  try {
    const folder=await realpath(directory);
    for (let number=1; number<=100; number++) {
      const path=join(folder,`${name}${number===1 ? "" : ` ${number}`}.md`);
      const saved=await writeExclusive(path,body,register);
      if (saved) return saved.result;
    }
  } catch (error) {
    if (error instanceof Error && !("code" in error)) throw error;
    throw new Error("要約を保存できません。保存先のアクセス権と空き容量を確認してください。");
  }
  throw new Error("同名のファイルがあります。別のフォルダを選択してください。");
}

export async function matchesSummaryFile({path,identity}:{path:string; identity:string}) {
  if (!isAbsolute(path) || !path.endsWith(".md")) return false;
  try {
    if (await realpath(dirname(path))!==dirname(path)) return false;
    const stat=await lstat(path,{bigint:true});
    return stat.isFile() && fileIdentity(stat)===identity;
  } catch { return false; }
}

export async function openInObsidian(path:string) {
  const url=`obsidian://open?path=${encodeURIComponent(path)}`;
  const launcher=Bun.spawn(["/usr/bin/open","-b","md.obsidian",url],{
    stdout:"ignore",stderr:"ignore",signal:AbortSignal.timeout(10_000),
  });
  return await launcher.exited===0;
}
