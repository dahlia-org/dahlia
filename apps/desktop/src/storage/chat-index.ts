import type { Database } from "bun:sqlite";
import { normalizeSearch } from "../contract/search";

type Document = {position:number; thread:string; body:string};
export const sources = [
  {table:"threads", field:"title", thread:"id", sign:"-", filter:""},
  {table:"messages", field:"body", thread:"thread", sign:"", filter:"AND thread_origin IS NOT 'notice'"},
] as const;

export class ChatIndex {
  private initialized=false;
  private source=0;
  private cursor=0;

  constructor(private db:Database) {}

  private initialize() {
    this.db.transaction(()=>{
      this.db.exec(`CREATE VIRTUAL TABLE temp.chat_documents USING fts5(thread UNINDEXED,body,tokenize='trigram case_sensitive 1');
        CREATE TEMP TABLE chat_pending(position INTEGER PRIMARY KEY)`);
      for (const {table,field,sign} of sources) {
        for (const event of ["INSERT",`UPDATE OF ${field}`,"DELETE"]) {
          const record=event==="DELETE" ? "old" : "new";
          this.db.exec(`CREATE TEMP TRIGGER chat_${table}_${event.split(" ")[0]} AFTER ${event} ON main.${table}
            BEGIN INSERT INTO chat_pending VALUES(${sign}${record}.rowid) ON CONFLICT DO NOTHING; END`);
        }
      }
    })();
    this.initialized=true;
  }

  private store(rows:Document[]) {
    const write=this.db.query<never, [number,string|null,string|null]>("INSERT OR REPLACE INTO chat_documents(rowid,thread,body) VALUES(?,?,?)");
    for (const {position,thread,body} of rows) write.run(position,thread,normalizeSearch(body));
  }

  private buildPage() {
    const {table,field,thread,sign,filter}=sources[this.source]!;
    const rows=this.db.query<Document, [number]>(`SELECT ${sign}rowid position,${thread} thread,${field} body FROM ${table}
      WHERE rowid>? ${filter} ORDER BY rowid LIMIT 16`).all(this.cursor);
    this.db.transaction(()=>this.store(rows))();
    if (rows.length===16) this.cursor=Math.abs(rows.at(-1)!.position);
    else {this.source++;this.cursor=0;}
  }

  private refreshPage() {
    const rows=this.db.query<{position:number}, []>("SELECT position FROM chat_pending LIMIT 16").all();
    if (!rows.length) return false;
    this.db.transaction(()=>{
      for (const {position} of rows) {
        const {table,thread,field,filter}=sources[position<0 ? 0 : 1];
        const document=this.db.query<Document, [number,number]>(`SELECT ? position,${thread} thread,${field} body FROM ${table} WHERE rowid=? ${filter}`)
          .get(position,Math.abs(position));
        if (document) this.store([document]);
        else this.db.run<[number]>("DELETE FROM chat_documents WHERE rowid=?",[position]);
        this.db.run<[number]>("DELETE FROM chat_pending WHERE position=?",[position]);
      }
    })();
    return true;
  }

  *documents(terms:string[]) {
    if (!this.initialized) this.initialize();
    while (this.source<sources.length) { this.buildPage(); yield []; }
    while (this.refreshPage()) yield [];
    const useIndex=terms.every(term=>Array.from(term).length>=3);
    const expression=terms.map(term=>`"${term.replaceAll('"','""')}"`).join(" OR ");
    const scan="SELECT rowid position,thread,body FROM chat_documents WHERE rowid>?";
    let cursor=Number.MIN_SAFE_INTEGER;
    while (true) {
      const page=useIndex
        ? this.db.query<Document, [number,string]>(`${scan} AND chat_documents MATCH ? ORDER BY rowid LIMIT 64`).all(cursor,expression)
        : this.db.query<Document, [number]>(`${scan} ORDER BY rowid LIMIT 64`).all(cursor);
      yield page;
      if (page.length<64) return;
      cursor=page.at(-1)!.position;
    }
  }
}
