import { existsSync, mkdirSync, readFileSync, readlinkSync, renameSync, symlinkSync, unlinkSync, writeFileSync } from "node:fs";
import { dirname, join } from "node:path";
import { Database } from "bun:sqlite";
import type { Connections } from "../contract/connections";

export function connectionStore(root:string,home:string,cli:string) {
  const path=join(root,"connections.json"),link=join(home,".local/bin/dahlia");
  function linked() {
    try { return readlinkSync(link)===cli; }
    catch { return false; }
  }
  return {
    link,linked,
    setLink(enabled:boolean) {
      if (enabled===true && !linked()) {
        mkdirSync(dirname(link),{recursive:true,mode:0o755});
        symlinkSync(cli,link);
      } else if (enabled===false && linked()) unlinkSync(link);
    },
    read():Connections {
      return existsSync(path) ? JSON.parse(readFileSync(path,"utf8")) : {accounts:[],toolAccounts:[],servers:[],models:[]};
    },
    save(next:Connections) {
      const temp=`${path}.${crypto.randomUUID()}`;
      writeFileSync(temp,JSON.stringify(next),{mode:0o600,flag:"wx"});
      renameSync(temp,path);
    },
  };
}

export async function withTokenLock<T>(root:string,host:string,run:()=>Promise<T>) {
  const lock=new Database(join(root,`oauth-${Bun.CryptoHasher.hash("sha256",host,"hex")}.lock`));
  try {
    const deadline=Date.now()+15000;
    for (;;) {
      try { lock.exec("BEGIN IMMEDIATE"); break; }
      catch (error) {
        if ((error as NodeJS.ErrnoException).code!=="SQLITE_BUSY" || Date.now()>deadline) throw error;
        await Bun.sleep(50);
      }
    }
    return await run();
  } finally { lock.close(); }
}
