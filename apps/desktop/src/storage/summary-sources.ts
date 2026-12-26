import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { SummarySource } from "../contract/library";
import type { Thinking } from "../contract/provider";
import type { SummaryImageCoverage } from "../contract/summary-images";

type Generation = Pick<SummarySource,"provider"|"model"|"detail"|"language">;
type RequestRow = SummaryImageCoverage & {provider:string;model:string;thinking:Thinking|null};

export function readSummarySource(db:Database,document:string):SummarySource|undefined {
  const generation=db.query<Generation, [string]>("SELECT provider,model,detail,language FROM summary_generations WHERE document=?").get(document);
  if (!generation) return;
  const revisions=db.query<{revision:string}, [string]>("SELECT revision FROM summary_sources WHERE document=? ORDER BY rowid").all(document).map(row=>row.revision);
  const effort=db.query<Pick<SummarySource,"thinking">, [string]>("SELECT thinking FROM summary_efforts WHERE document=?").get(document);
  const source:SummarySource={...generation,...effort,revisions};
  const request=db.query<RequestRow, [string]>(`SELECT provider,model,thinking,images total,described,failed,timed_out timedOut
    FROM summary_requests WHERE document=?`).get(document);
  if (request) {
    const {provider,model,thinking,...images}=request;
    source.requested=thinking ? {provider,model,thinking} : {provider,model};
    if (images.total) source.images=images;
  }
  return source;
}

export function writeSummarySource(db:Database,meeting:string,document:string,source:SummarySource) {
  const {requested,images}=source;
  db.run<[string,string,string,string,string]>("INSERT INTO summary_generations VALUES (?,?,?,?,?)",[document,source.provider,source.model,source.detail,source.language]);
  if (source.thinking) db.run<[string,string]>("INSERT INTO summary_efforts VALUES (?,?)",[document,source.thinking]);
  if (requested) db.run<[string,string,string,string|null,number,number,number,number]>("INSERT INTO summary_requests VALUES (?,?,?,?,?,?,?,?)",[
    document,requested.provider,requested.model,requested.thinking ?? null,
    images?.total ?? 0,images?.described ?? 0,images?.failed ?? 0,images?.timedOut ?? 0,
  ]);
  const insert=db.query<never, [string,string,InputId<"meeting">]>(`INSERT INTO summary_sources SELECT ?,v.id FROM transcript_revisions v
    JOIN transcripts t ON t.id=v.transcript JOIN recordings r ON r.id=t.recording WHERE v.id=? AND r.meeting=?`);
  for (const revision of source.revisions) {
    if (!insert.run(document,revision,meeting).changes) throw new Error("要約元の文字起こしが見つかりません。");
  }
}
