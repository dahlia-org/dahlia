import { mkdirSync, readFileSync, renameSync, writeFileSync } from "node:fs";
import { join } from "node:path";

export class ProviderConnection {
  private readonly path:string;
  private current?:string;

  constructor(private profile:string) {
    this.path=join(profile,"connection-id");
    try {
      const stored=readFileSync(this.path,"utf8");
      if (/^[a-f0-9]{8}(?:-[a-f0-9]{4}){3}-[a-f0-9]{12}$/.test(stored)) this.current=stored;
    } catch { }
    if (!this.current) {
      try { this.rotate(); } catch { this.current=undefined; }
    }
  }

  get id() { return this.current; }

  rotate() {
    this.current=undefined;
    const next=crypto.randomUUID();
    const temporary=`${this.path}.${next}`;
    mkdirSync(this.profile,{recursive:true,mode:0o700});
    writeFileSync(temporary,next,{mode:0o600,flag:"wx",flush:true});
    renameSync(temporary,this.path);
    this.current=next;
  }
}
