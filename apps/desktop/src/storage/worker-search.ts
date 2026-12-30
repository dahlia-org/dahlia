import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { normalizeSearch, searchTerms } from "../contract/search";
import type { WorkerSummary } from "../contract/tasks";
import { resultThread } from "./task-replies";

type Page = {items:WorkerSummary[]; next:string|null};

function *workerText(db:Database,worker:WorkerSummary) {
  const task=db.query<{thread:InputId<"thread">|null; title:string|null; prompt:string}, [string]>(`SELECT ${resultThread} AS thread,c.title,t.prompt FROM tasks t
    LEFT JOIN threads c ON c.id=t.thread WHERE t.id=?`).get(worker.id);
  if (!task) return;
  if (task.title) yield task.title;
  yield task.prompt;
  if (!task.thread) return;
  const messages=db.query<{position:number; body:string}, [string,InputId<"thread">,number]>(`SELECT rowid AS position,body FROM messages
    WHERE task=? AND thread=? AND rowid<? ORDER BY rowid DESC LIMIT 8`);
  let before=Number.MAX_SAFE_INTEGER;
  while (true) {
    const rows=messages.all(worker.id,task.thread,before);
    for (const row of rows) yield row.body;
    if (rows.length<8) return;
    before=rows.at(-1)!.position;
  }
}

export async function searchWorkers(db:Database,list:(cursor:string|null)=>Page,query:string,cursor:string|null,
                                    limit:number,signal:AbortSignal):Promise<Page> {
  if (query.length>256 || query.includes("\0")) throw new Error("Invalid search");
  const terms=searchTerms(query);
  if (!terms.length) throw new Error("Invalid search");
  const items:WorkerSummary[]=[];
  let start=performance.now();
  do {
    signal.throwIfAborted();
    const page=list(cursor);
    for (const item of page.items) {
      let remaining=terms;
      for (const text of workerText(db,item)) {
        if (performance.now()-start>=4) {
          await Bun.sleep(0);
          signal.throwIfAborted();
          start=performance.now();
        }
        const normalized=normalizeSearch(text);
        remaining=remaining.filter(term=>!normalized.includes(term));
        if (!remaining.length) break;
      }
      if (remaining.length) continue;
      if (items.length===limit) return {items,next:items.at(-1)!.id};
      items.push(item);
    }
    cursor=page.next;
  } while (cursor);
  return {items,next:null};
}
