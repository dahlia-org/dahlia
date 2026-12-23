import { constants, open } from "node:fs/promises";

export async function readProfile(path:string,signal:AbortSignal) {
  try {
    const file=await open(path,constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
    try {
      if (!(await file.stat()).isFile()) return "";
      const bytes=await file.readFile({signal});
      if (bytes.includes(0)) return "";
      return new TextDecoder("utf-8",{fatal:true}).decode(bytes);
    } finally { await file.close(); }
  } catch {
    signal.throwIfAborted();
    return "";
  }
}
