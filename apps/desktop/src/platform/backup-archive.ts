import { constants, copyFile, link, lstat, mkdtemp, open, rm } from "node:fs/promises";
import { join } from "node:path";

export const archiveLimit = 2 * 1024 ** 3 + 4 * 1024 ** 2;
export const transferError = ()=>new Error("バックアップの転送を完了できませんでした。ファイルと接続を確認してください。");

export async function stageLocalBackup(source:string,directory:string,check:()=>void) {
  for (const name of ["manifest.json","database.sqlite"]) {
    check();
    const path=join(source,name);
    const file=await lstat(path);
    if (!file.isFile() || (name==="manifest.json" && file.size>65536)) throw new Error("バックアップを検証できませんでした。");
    check();
    await copyFile(path,join(directory,name),constants.COPYFILE_EXCL | constants.COPYFILE_FICLONE);
  }
  check();
}

export async function runArchive(helper:string,action:"pack-backup"|"unpack-backup",cwd:string,signal:AbortSignal) {
  signal.throwIfAborted();
  const child=Bun.spawn([helper,action],{cwd,signal,stdout:"ignore",stderr:"ignore"});
  const code=await child.exited;
  signal.throwIfAborted();
  if (code!==0) throw new Error("バックアップの形式または空き容量を確認してください。");
}

export async function publishBackup(source:string,directory:string,id:string,signal:AbortSignal) {
  signal.throwIfAborted();
  const staging=await mkdtemp(join(directory,".dahlia-backup-"));
  try {
    const complete=join(staging,"backup.tar.gz");
    await saveArchive(new Response(Bun.file(source)),complete,signal);
    signal.throwIfAborted();
    await link(complete,join(directory,`${id}.tar.gz`));
  } catch (error) {
    if ((error as NodeJS.ErrnoException).code==="EEXIST") throw new Error("同名のファイルがあります。別のフォルダを選択してください。");
    throw error;
  } finally { await rm(staging,{recursive:true,force:true}); }
}

export async function saveArchive(response:Response,path:string,signal:AbortSignal) {
  if (!response.ok || !response.body || Number(response.headers.get("content-length"))>archiveLimit) throw transferError();
  const file=await open(path,"wx",0o600);
  const reader=response.body.getReader();
  try {
    let size=0;
    for (;;) {
      const {done,value:bytes}=await reader.read();
      signal.throwIfAborted();
      if (done) break;
      size+=bytes.byteLength;
      if (size>archiveLimit) throw transferError();
      await file.writeFile(bytes);
    }
    if (!size) throw transferError();
  } finally { await reader.cancel().catch(()=>{}); await file.close(); }
}
