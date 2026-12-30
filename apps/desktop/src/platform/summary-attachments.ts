import { lstat, mkdir, open, readFile, realpath, unlink } from "node:fs/promises";
import { join } from "node:path";
import { imageFormat, screenshotFormats } from "../contract/screenshot-format";

export type WriteImage=(bytes:Uint8Array,validate:()=>void)=>Promise<string>;

export function fileIdentity(stat:{dev:bigint; ino:bigint; birthtimeNs:bigint}) {
  return `${stat.dev}:${stat.ino}:${stat.birthtimeNs}`;
}

type OwnedFile={path:string;identity:string;hash:string;size:number};

export async function unchanged({path,identity,hash,size}:OwnedFile) {
  const entry=await lstat(path,{bigint:true}).catch(()=>undefined);
  if (!entry?.isFile() || fileIdentity(entry)!==identity || entry.size!==BigInt(size)) return false;
  if (size) {
    const bytes=await readFile(path).catch(()=>undefined);
    if (!bytes || Bun.SHA256.hash(bytes,"hex")!==hash) return false;
  }
  const latest=await lstat(path,{bigint:true}).catch(()=>undefined);
  return !!latest && fileIdentity(latest)===identity && latest.ctimeNs===entry.ctimeNs;
}

export async function removeUnchanged(file:OwnedFile) {
  if (await unchanged(file)) await unlink(file.path).catch(()=>{});
}

const imageError="要約の画像を保存できません。保存先の Dahlia-Images を確認してください。";

// Another export must not reuse an attachment while its owner can still roll it back.
let active:Promise<void>|undefined;
export async function withSummaryImages<T>(directory:string,publish:(write:WriteImage,verify:()=>Promise<void>)=>Promise<T>) {
  const previous=active;
  const done=Promise.withResolvers<void>();
  active=done.promise;
  const created:OwnedFile[]=[];
  const required=new Map<string,OwnedFile>();
  async function verify() {
    for (const file of required.values()) {
      if (await realpath(file.path).catch(()=>undefined)!==file.path || !await unchanged(file)) throw new Error(imageError);
    }
  }
  async function write(bytes:Uint8Array,validate:()=>void) {
    const hash=Bun.SHA256.hash(bytes,"hex");
    const name=hash+"."+screenshotFormats[imageFormat(bytes)].extension;
    try {
      const folder=join(await realpath(directory),"Dahlia-Images");
      const path=join(folder,name);
      await mkdir(folder,{recursive:true,mode:0o700});
      if (await realpath(folder)!==folder) throw new Error();
      const file=await open(path,"wx",0o600).catch(error=>{
        if (error.code!=="EEXIST") throw error;
      });
      if (file) {
        try {
          const owned={path,identity:fileIdentity(await file.stat({bigint:true})),hash,size:0};
          created.push(owned);
          required.set(path,owned);
          validate();
          owned.size=bytes.length;
          try { await file.writeFile(bytes); }
          catch (error) {
            // A full disk can leave a partial image at the final name.
            owned.size=(await file.stat()).size;
            owned.hash=Bun.SHA256.hash(bytes.subarray(0,owned.size),"hex");
            throw error;
          }
        } finally { await file.close(); }
      } else {
        const stat=await lstat(path,{bigint:true});
        if (!stat.isFile() || stat.size!==BigInt(bytes.length)) throw new Error();
        required.set(path,{path,identity:fileIdentity(stat),hash,size:bytes.length});
      }
      return "Dahlia-Images/"+name;
    } catch (error) {
      if (error instanceof Error && error.message && !("code" in error)) throw error;
      throw new Error(imageError);
    }
  }
  try {
    if (previous) await previous;
    return await publish(write,verify);
  } catch (error) {
    for (const file of created) await removeUnchanged(file);
    throw error;
  } finally {
    if (active===done.promise) active=undefined;
    done.resolve();
  }
}
