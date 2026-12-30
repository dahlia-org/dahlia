import type { Database } from "bun:sqlite";
import { meetingShots, readCrop } from "./image-analysis";
import { isMeetingVisible } from "./meeting-selection";
import { hasSummaryContent } from "./summary-links";
import { summaryMarkdown } from "./summary-markdown";
import { savedStructure } from "./summary-structure";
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
    if (!row) throw new Error("保存済みの要約を確認し、もう一度お試しください。");
    return row;
  }

  markdown(target:SummaryTarget) {
    if (!isMeetingVisible(this.db,this.workspace,target.id)) throw new Error("会議が見つかりません。");
    const row=this.resolve(target);
    const structure=savedStructure(this.db,row.version);
    const body=structure ? summaryMarkdown(structure,true) : row.body;
    if (!hasSummaryContent(row.body,()=>meetingShots(this.db,target.id),structure)) throw new Error("保存済みの要約を確認し、もう一度お試しください。");
    return {...row,body};
  }

  destination(target: SummaryTarget) {
    const {version}=this.resolve(target);
    return this.db.query<Destination, [string]>("SELECT token,path,identity FROM summary_exports WHERE document=?").get(version);
  }

  referencePort() {
    const row=this.db.query<{token:string},[string]>(`SELECT e.token FROM summary_exports e
      JOIN document_versions v ON v.id=e.document JOIN meetings m ON m.id=v.meeting
      WHERE m.workspace=? AND e.token GLOB 'local:*' LIMIT 1`).get(this.workspace);
    if (!row) return;
    const port=Number(row.token.split(":")[1]);
    if (Number.isInteger(port) && port>=1024 && port<=65535) return port;
  }

  reference(document:string,shot:string) {
    const row=this.db.query<{token:string; meeting:string; crop:string|null},[string,string,string]>(`
      SELECT x.token,v.meeting,e.crop FROM summary_exports x
      JOIN document_versions v ON v.id=x.document JOIN meetings m ON m.id=v.meeting
      JOIN screenshots s ON s.meeting=m.id LEFT JOIN shot_edits e ON e.shot=s.id
      LEFT JOIN shot_info a ON a.shot=s.id LEFT JOIN meeting_info i ON i.meeting=m.id
      WHERE x.document=? AND x.token GLOB 'local:*' AND v.kind='summary' AND m.workspace=? AND s.id=?
        AND coalesce(i.trashed,0)=0 AND coalesce(a.hidden,0)=0`).get(document,this.workspace,shot);
    if (row) return {...row,crop:readCrop(row.crop)};
  }

  remember(version:string, path:string, identity:string, token:string=crypto.randomUUID()) {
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
