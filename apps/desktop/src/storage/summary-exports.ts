import type { Database } from "bun:sqlite";
import type { SummaryTarget } from "../contract/library";

type Destination = {token:string; path:string; identity:string};

export class SummaryExports {
  constructor(private db: Database, private workspace: string) {}

  resolve({id,current,revision}: SummaryTarget) {
    const row=this.db.query<{version:string; title:string; body:string}, [string|null,string,string,string]>(`
      SELECT v.id AS version,m.title,v.body FROM meetings m
      JOIN documents d ON d.meeting=m.id AND d.kind='summary'
      JOIN document_versions v ON v.meeting=m.id AND v.kind=d.kind AND v.id=coalesce(?,d.current)
      WHERE m.id=? AND m.workspace=? AND coalesce(d.change_token,d.current)=?`)
      .get(revision ?? null,id,this.workspace,current);
    if (!row?.body.trim()) throw new Error("保存済みの要約を確認し、もう一度お試しください。");
    return row;
  }

  destination(target: SummaryTarget) {
    const {version}=this.resolve(target);
    return this.db.query<Destination, [string]>("SELECT token,path,identity FROM summary_exports WHERE document=?").get(version);
  }

  remember(version:string, path:string, identity:string) {
    const token=crypto.randomUUID();
    this.db.run<[string,string,string,string]>(`INSERT INTO summary_exports(document,token,path,identity) VALUES(?,?,?,?)
      ON CONFLICT(document) DO UPDATE SET token=excluded.token,path=excluded.path,identity=excluded.identity`,
      [version,token,path,identity]);
    return token;
  }

  forget(target:SummaryTarget, token:string) {
    const {version}=this.resolve(target);
    if (!this.db.run<[string,string]>("DELETE FROM summary_exports WHERE document=? AND token=?",[version,token]).changes) {
      throw new Error("保存先が変わりました。要約を開き直してください。");
    }
  }
}
