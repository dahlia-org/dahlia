import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import type { ChatTarget } from "../contract/assistant";
import type { ModelChoice } from "../contract/provider";
import { validModelChoice } from "../contract/generation-models";
import { threadExcerpt, type ThreadRun, type ThreadRunPage } from "../contract/thread-runs";

const columns=`r.id,r.parent,r.destination,CASE WHEN r.destination=?1 THEN p.title ELSE d.title END AS title,r.created,r.started,r.finished,r.status,r.delivery,r.model,
  substr(r.prompt,1,240) prompt`;
const tables=`FROM thread_runs r JOIN threads d ON d.id=r.destination JOIN threads p ON p.id=r.parent`;
const visible=`d.archived=0 AND p.archived=0 AND NOT EXISTS (SELECT 1 FROM meeting_info WHERE meeting IN (d.meeting,p.meeting) AND trashed=1)`;
const pending=`(r.status IN ('queued','running') OR r.delivery IN ('pending','relaying'))`;
type Row=Omit<ThreadRun,"model"|"truncated"> & {model:string;characters:number};
type StoredJob=Pick<ThreadRun,"id"|"parent"|"destination"|"status"|"prompt"> & {
  attempt:string; through:number; callerThrough:number; connection:string; model:string; recipient:string; started:number|null; contextDigest:string|null;
};
export type ThreadJob=Omit<StoredJob,"model"|"recipient"> & {model:ModelChoice;recipient:ModelChoice};

export function storedModel(raw:string):ModelChoice|undefined {
  let choice:unknown;
  try { choice=JSON.parse(raw); } catch { return; }
  if (!validModelChoice(choice)) return;
  const {provider,model,thinking}=choice;
  return {provider,model,...thinking!==undefined && {thinking}};
}

// Rows with a malformed model are left out of views instead of failing the whole page.
function present({model,characters,...row}:Row):ThreadRun|undefined {
  const choice=storedModel(model);
  if (choice) return {...row,model:choice,truncated:characters>threadExcerpt};
}

export function requestsByMessage(db:Database,thread:string,positions:number[]) {
  const groups=new Map<number,ThreadRun[]>();
  if (!positions.length) return groups;
  const rows=db.query<Row & {anchor:number}, [string,string]>(`SELECT ${columns},NULL AS excerpt,0 AS characters,
    coalesce(r.reply_position,r.caller_through) anchor ${tables}
    WHERE r.parent=?1 AND coalesce(r.reply_position,r.caller_through) IN (SELECT value FROM json_each(?2))
    AND ${visible} ORDER BY r.rowid DESC`).iterate(thread,JSON.stringify(positions));
  for (const {anchor,...row} of rows) {
    const run=present(row);
    if (!run) continue;
    const group=groups.get(anchor) ?? [];
    group.push(run);
    groups.set(anchor,group);
  }
  return groups;
}

export class ThreadRunQueries {
  constructor(protected db:Database) {}

  incoming(thread:string,before?:string):ThreadRunPage {
    const rows=this.db.query<Row, [string,string|null]>(`SELECT ${columns},NULL AS excerpt,0 AS characters ${tables}
      WHERE r.destination=?1 AND ${visible} AND (?2 IS NULL OR r.rowid<(
        SELECT rowid FROM thread_runs WHERE id=?2 AND destination=?1))
      ORDER BY r.rowid DESC LIMIT 13`).all(thread,before ?? null);
    return {items:rows.slice(0,12).map(present).filter(run=>!!run),next:rows.length>12 ? rows[11]!.id : undefined};
  }

  read(parent:string,destination:string,id?:string) {
    const row=this.db.query<Row, [string,string,string|null]>(`SELECT ${columns},substr(answer.body,1,${threadExcerpt}) excerpt,
      coalesce(length(answer.body),0) characters ${tables}
      LEFT JOIN messages answer ON answer.thread_run=r.id AND answer.thread_origin='answer' AND answer.thread=d.id
      WHERE r.parent=?1 AND r.destination=?2 AND (?3 IS NULL OR r.id=?3)
      ORDER BY r.rowid DESC LIMIT 1`).get(parent,destination,id ?? null);
    const run=row && present(row);
    if (!run) throw new Error("Thread run unavailable");
    return run;
  }

  forWait(parent:string,destination:string,id?:string) {
    const pending=id ?? this.db.query<{id:string}, [string,string]>(`SELECT id FROM thread_runs
      WHERE parent=? AND destination=? AND status NOT IN ('queued','running') AND delivery='pending'
      ORDER BY rowid LIMIT 1`).get(parent,destination)?.id;
    return this.read(parent,destination,pending);
  }

  cancellable(parent:string,destination:string,id?:string) {
    return this.db.query<{id:string; prompt:string}, [string,string,string|null]>(`SELECT id,substr(prompt,1,240) prompt FROM thread_runs
      WHERE parent=?1 AND destination=?2 AND (?3 IS NULL OR id=?3) AND status IN ('queued','running') ORDER BY rowid`)
      .all(parent,destination,id ?? null);
  }

  blocked(target:ChatTarget) {
    if (target.scope==="agent") return [];
    return this.db.query<{id:string}, [InputId<"meeting">|null]>(`SELECT DISTINCT t.id FROM thread_runs r JOIN threads t
      ON (r.parent=t.id AND r.delivery IN ('pending','relaying') OR r.destination=t.id AND r.status IN ('queued','running'))
      WHERE ${pending} AND t.meeting IS ? AND t.agent IS NULL`).all(target.scope ? null : target.id).map(item=>item.id);
  }

  get pending() { return !!this.db.query<{"1":number}, []>(`SELECT 1 FROM thread_runs r WHERE ${pending} LIMIT 1`).get(); }

  next(excluded:string[],notify:boolean):ThreadJob|undefined {
    const rows=this.db.query<StoredJob, [string,number]>(`SELECT r.id,r.parent,r.attempt,r.destination,r.status,r.started,r.prompt,r.through,r.caller_through callerThrough,
      r.context_digest contextDigest,
      r.connection,r.model,r.recipient FROM thread_runs r WHERE ${pending}
      AND (r.status='queued' OR (?2 AND r.status NOT IN ('queued','running') AND r.delivery='pending'))
      AND (CASE WHEN r.status='queued' THEN r.destination ELSE r.parent END) NOT IN (SELECT value FROM json_each(?1))
      ORDER BY (r.status='queued' AND r.started IS NOT NULL) DESC,r.rowid`).all(JSON.stringify(excluded),Number(notify));
    for (const row of rows) {
      const model=storedModel(row.model), recipient=storedModel(row.recipient);
      if (model && recipient) return {...row,model,recipient};
      // A run whose model cannot be read can never run or report, so it ends instead of staying pending.
      this.db.run<[number|null,string]>(`UPDATE thread_runs SET status=CASE WHEN status IN ('queued','running') THEN 'failed' ELSE status END,
        finished=coalesce(finished,?),delivery=CASE WHEN delivery IN ('pending','relaying') THEN 'held' ELSE delivery END WHERE id=?`,
        [Date.now(),row.id]);
    }
  }
}
