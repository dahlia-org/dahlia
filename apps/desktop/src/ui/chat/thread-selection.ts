import type { ChatTarget, Thread, ThreadMark } from "../../contract/assistant";

export type ThreadGroup="chat"|"settled"|"archived";
export type Selection={group:ThreadGroup; anchor:string; ids:Set<string>};

export function returnToAgent(target:ChatTarget,dialogue:string|undefined,selected:string) {
  return target.scope==="agent" && dialogue && dialogue!==selected ? dialogue : undefined;
}

export function hasUnread(row:Thread) {
  return !!row.unreadReply || !!row.worker && !row.worker.seen;
}

export function matchingThreads(threads:Thread[],query="") {
  const terms=query.normalize("NFKC").toLowerCase().trim().split(/\s+/).filter(Boolean);
  const groups:Record<ThreadGroup,Thread[]>={chat:[],settled:[],archived:[]};
  for (const item of threads) {
    if (terms.length) {
      const title=item.title.normalize("NFKC").toLowerCase();
      if (!terms.every(term=>title.includes(term))) continue;
    }
    groups[item.archived ? "archived" : item.settled ? "settled" : "chat"].push(item);
  }
  return groups;
}

export function extendSelection(previous:Selection|undefined,group:ThreadGroup,rows:Thread[],id:string,
  {metaKey,shiftKey}:Pick<MouseEvent,"metaKey"|"shiftKey">):Selection|undefined {
  const same=previous?.group===group ? previous : undefined;
  const anchor=rows.findIndex(row=>row.id===same?.anchor);
  const end=rows.findIndex(row=>row.id===id);
  if (end<0 || group==="archived") return;
  const ids=new Set(metaKey ? rows.filter(row=>same?.ids.has(row.id)).map(row=>row.id) : []);
  if (shiftKey && anchor>=0) {
    for (const row of rows.slice(Math.min(anchor,end),Math.max(anchor,end)+1)) ids.add(row.id);
    return {group,anchor:rows[anchor]!.id,ids};
  }
  if (ids.has(id)) ids.delete(id);
  else ids.add(id);
  if (ids.size) return {group,anchor:id,ids};
}

export function placementMarks(rows:Thread[]):ThreadMark[] {
  return rows.filter(row=>!row.archived && !row.activity).map(({id,last,worker})=>({
    id,last,worker:worker && {revision:worker.revision,placement:worker.placement},
  }));
}
