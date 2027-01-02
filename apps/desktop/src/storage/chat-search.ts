import type { InputId } from "../contract/ids";
import type { Database } from "bun:sqlite";
import { chatSearchPageSize, chatSearchRefreshLimit, type ChatHit, type ChatSearch } from "../contract/assistant";
import { normalizeSearch, searchTerms } from "../contract/search";
import { ChatIndex } from "./chat-index";
import { matchPreview } from "./search-ranking";
import { projectSelection } from "./search-facets";

type Match = {mask:number; position:number; term:string};
type Owner = {thread:string; title:string; updated:number; archived:number; meeting:string|null; agent:string|null; label:string|null};
type Scope = [string,string|null,string|null];
export const visibleThreads=`SELECT t.id thread,t.title,t.updated,t.archived,t.meeting,t.agent,coalesce(m.title,a.name) label
  FROM threads t LEFT JOIN meetings m ON m.id=t.meeting AND m.workspace=t.workspace
  LEFT JOIN meeting_info i ON i.meeting=m.id LEFT JOIN agents a ON a.id=t.agent AND a.workspace=t.workspace
  WHERE t.workspace=?1 AND (t.meeting IS NULL OR (m.id IS NOT NULL AND coalesce(i.trashed,0)=0))
    AND (t.agent IS NULL OR a.id IS NOT NULL)`;

function hit(row:Owner,match?:Match):ChatHit {
  const {thread,title,updated,archived,meeting,agent,label}=row;
  const target=meeting ? {id:meeting} : agent ? {id:agent,scope:"agent" as const} : {id:"",scope:"personal" as const};
  return {thread,title,updated,archived:!!archived,target,label:label ?? undefined,position:match && match.position>0 ? match.position : undefined};
}

export class ConversationSearch {
  private index:ChatIndex;
  constructor(private db:Database,private workspace:string) { this.index=new ChatIndex(db); }

  visible(thread:string) {
    return this.db.query<Owner, [string,string]>(`${visibleThreads} AND t.id=?2`).get(this.workspace,thread);
  }

  links(threads:string[]) {
    return threads.flatMap(thread=>{
      const row=this.visible(thread);
      return row && !row.archived ? [hit(row)] : [];
    });
  }

  private *query(input:ChatSearch,scope?:Scope,otherThan?:string) {
    const {query,surface,from=Number.MIN_SAFE_INTEGER,until=Number.MAX_SAFE_INTEGER,offset=0,limit=chatSearchPageSize}=input;
    const projects=projectSelection(input);
    if (typeof query!=="string" || query.length>256 || query.includes("\0") || ![from,until,offset,limit].every(Number.isSafeInteger) ||
        limit<1 || limit>chatSearchRefreshLimit || (input.limit!==undefined && surface!=="sidebar") ||
        from>until || offset<0) throw new Error("検索条件を確認してください。");
    const terms=searchTerms(query);
    if (!terms.length && surface==="references" && !scope && !projects && from===Number.MIN_SAFE_INTEGER && until===Number.MAX_SAFE_INTEGER) {
      const rows=this.db.query<Owner, [string,number,number]>(`${visibleThreads} ORDER BY t.updated DESC,t.rowid DESC LIMIT ?2 OFFSET ?3`)
        .all(this.workspace,limit+1,offset);
      return {items:rows.slice(0,limit).map(row=>hit(row)),more:rows.length>limit};
    }
    if (!terms.length) return {items:[],more:false};
    const matches=new Map<string,Match>();
    const all=(1<<terms.length)-1;
    for (const rows of this.index.documents(terms)) {
      for (const {thread,position,body} of rows) {
        const previous=matches.get(thread);
        if (previous?.position && previous.position<0 && previous.mask===all) continue;
        let mask=0, first="";
        terms.forEach((term,index)=>{
          if (body.includes(term)) { mask|=1<<index; first ||= term; }
        });
        if (mask) matches.set(thread,{mask:mask|(previous?.mask ?? 0),position,term:first});
      }
      yield;
    }
    const owner=this.db.query<Owner, [string,string,number,number,string,number,InputId<"meeting">|null,string|null]>(`${visibleThreads} AND t.id=?2 AND t.updated>=?3 AND t.updated<?4
        AND (?5='' OR m.project_id IN (SELECT value FROM json_each(?5)))
        AND (?6=0 OR (t.meeting IS ?7 AND t.agent IS ?8))`);
    const current=(thread:string)=>owner.get(this.workspace,thread,from,until,projects,Number(!!scope),scope?.[1] ?? null,scope?.[2] ?? null);
    const found:ChatHit[]=[];
    let scanned=0;
    for (const [thread,match] of matches) {
      if (++scanned%64===0) yield;
      if (match.mask!==all) continue;
      const row=current(thread);
      if (row && (!otherThan || (!row.archived && row.thread!==otherThan))) found.push(hit(row,match));
    }
    found.sort((left,right)=>right.updated-left.updated || left.thread.localeCompare(right.thread));
    const items=found.slice(offset,offset+limit);
    if (otherThan) return {items,more:offset+limit<found.length};
    const message=this.db.query<{body:string}, [InputId<"thread">,number]>("SELECT body FROM messages WHERE thread=? AND rowid=?");
    for (const item of items) {
      const text=item.position ? message.get(item.thread,item.position)?.body : item.title;
      const {term}=matches.get(item.thread)!;
      const index=text ? normalizeSearch(text).indexOf(term) : -1;
      if (text && index>=0) Object.assign(item,matchPreview({text,index,term}));
      yield;
    }
    const visible=items.filter(item=>{
      const row=current(item.thread);
      return row && row.title===item.title && row.updated===item.updated && (row.label ?? undefined)===item.label &&
        (row.meeting ?? row.agent ?? "")===item.target.id && !!row.archived===item.archived;
    });
    return {items:visible,more:offset+limit<found.length};
  }

  async search(input:ChatSearch,scope?:Scope,signal?:AbortSignal,otherThan?:string) {
    const query=this.query(input,scope,otherThan);
    await Bun.sleep(0);
    while (true) {
      const start=performance.now();
      do {
        signal?.throwIfAborted();
        const page=query.next();
        if (page.done) return page.value;
      } while (performance.now()-start<4);
      await Bun.sleep(0);
    }
  }
}
