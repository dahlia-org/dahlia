import { join } from "node:path";
import { lstat } from "node:fs/promises";

export async function storageBytes(root:string, databaseName:string) {
  const child = Bun.spawn(["/usr/bin/du","-kd","1","."], {cwd:root,stdin:"ignore",stdout:"pipe",stderr:"ignore",timeout:15_000});
  let stdout = "";
  let outputBytes = 0;
  const decoder = new TextDecoder();
  const reader = child.stdout.getReader();
  try {
    while (true) {
      const {done,value} = await reader.read();
      if (done) break;
      outputBytes+=value.byteLength;
      if (outputBytes>8*1024*1024) throw new Error("Disk usage output too large");
      stdout+=decoder.decode(value,{stream:true});
    }
    stdout+=decoder.decode();
    if (await child.exited!==0) throw new Error("Cannot measure disk usage");
  } finally {
    reader.releaseLock();
    if (child.exitCode===null) child.kill();
  }
  const usage = {recordings:0,database:0,backups:0,ai:0,other:0};
  let total:number|undefined;
  for (const row of stdout.trimEnd().split("\n")) {
    const [size,path] = row.split("\t");
    const bytes = Number(size)*1024;
    if (!path || !Number.isSafeInteger(bytes) || bytes<0) throw new Error("Invalid disk usage");
    if (path===".") total=bytes;
    else if (/^\.\/[\da-f]{8}-(?:[\da-f]{4}-){3}[\da-f]{12}$/i.test(path)) usage.recordings+=bytes;
    else if (path==="./Backups" || path==="./BackupTransfers") usage.backups+=bytes;
    else if (path==="./agents" || path==="./providers" || path==="./runtime") usage.ai+=bytes;
  }
  if (total===undefined) throw new Error("Missing disk usage");
  const remaining = total-usage.recordings-usage.backups-usage.ai;
  for (const suffix of ["","-wal","-shm","-journal"]) {
    try { usage.database+=(await lstat(join(root,databaseName+suffix))).blocks*512; }
    catch (error) { if ((error as NodeJS.ErrnoException).code!=="ENOENT") throw error; }
  }
  usage.database=Math.min(usage.database,remaining);
  usage.other=remaining-usage.database;
  return usage;
}
