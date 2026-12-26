import type { Database } from "bun:sqlite";
import type { SearchAnalyzer } from "../contract/search-dictionary";
import type { DocumentKind, IndexSlot } from "./search-schema";
import { digestText, FieldPostings, partitionFor } from "./search-postings";
import { indexSource } from "./search-sources";

type Job = {kind: DocumentKind; target: string; ticket: string};
type ChangedField = {name: string; digest: string; text: string};
const chunkSize = 8192;

function* chunks(text: string) {
  for (let start = 0; start < text.length;) {
    let end = Math.min(start + chunkSize, text.length);
    if (end < text.length) {
      const boundary = text.lastIndexOf("\n", end - 1);
      if (boundary > start + chunkSize / 2) end = boundary + 1;
      else if (text.charCodeAt(end) >= 0xdc00 && text.charCodeAt(end) <= 0xdfff) end--;
    }
    yield text.slice(start, end);
    start = end;
  }
}

async function analyzeFields(fields: ChangedField[], target: string, analyzer: SearchAnalyzer, signal: AbortSignal) {
  const partition = partitionFor(target);
  const results = [];
  const batch = fields.reduce((size, field) => size + field.text.length, 0) <= chunkSize
    ? await analyzer.tokenize(fields.map(field => field.text), signal) : undefined;
  for (const [index, {name, digest, text}] of fields.entries()) {
    const postings = new FieldPostings();
    if (batch) postings.add(text, batch[index]!);
    else {
      for (const chunk of chunks(text)) {
        const [tokens] = await analyzer.tokenize([chunk], signal);
        postings.add(chunk, tokens!);
      }
    }
    results.push({name, digest, ...postings.encode(partition)});
  }
  return results;
}

export class SearchProjection {
  constructor(private db: Database, readonly slot: IndexSlot) {}

  pending(cleanupOnly = false) {
    const filter = cleanupOnly ? `AND (
      (kind='meeting' AND NOT EXISTS(SELECT 1 FROM meetings WHERE id=target)) OR
      (kind='project' AND NOT EXISTS(SELECT 1 FROM projects WHERE id=target)) OR
      (kind='image' AND NOT EXISTS(SELECT 1 FROM screenshots s LEFT JOIN shot_info a ON a.shot=s.id
        WHERE s.id=target AND coalesce(a.hidden,0)=0)))` : "";
    return this.db.query<Job, [number]>(`SELECT kind,target,ticket FROM search_jobs
      WHERE slot=? AND attempts<5 ${filter} ORDER BY attempts,rowid LIMIT 1`).get(this.slot);
  }

  counts() {
    return this.db.query<{remaining:number; failed:number}, [number]>(`SELECT count(*) remaining,
      count(*) FILTER(WHERE attempts>=5) failed FROM search_jobs WHERE slot=?`).get(this.slot)!;
  }

  failed(scope: "all" | "published" | "images") {
    const filter = scope === "published" ? "kind='meeting'" : scope === "images" ? "kind='image'" : "kind<>'image'";
    return !!this.db.query<{"1":number}, [number]>(`SELECT 1 FROM search_jobs WHERE slot=? AND attempts>=5 AND ${filter} LIMIT 1`).get(this.slot);
  }

  retry(job: Job) {
    this.db.run<[number,string,string,string]>("UPDATE search_jobs SET attempts=attempts+1 WHERE slot=? AND kind=? AND target=? AND ticket=?",
      [this.slot, job.kind, job.target, job.ticket]);
  }

  async update(job: Job, load: () => Promise<SearchAnalyzer>, signal: AbortSignal, beforeWrite: () => Promise<void>) {
    const {db, slot} = this;
    const {kind, target, ticket} = job;
    const previous = db.query<{rowid:number; field:string; digest:string}, [string,string]>(`SELECT id AS rowid,field,digest FROM search_spans${slot} WHERE kind=? AND target=?`).all(kind, target);
    const stale = new Map(previous.map(row => [row.field, row]));
    const changed: ChangedField[] = [];
    for (const [name, text] of Object.entries(indexSource(db, kind, target) ?? {})) {
      if (!text) continue;
      const digest = digestText(text);
      if (stale.get(name)?.digest === digest) stale.delete(name);
      else changed.push({name, text, digest});
    }
    const next = changed.length ? await analyzeFields(changed, target, await load(), signal) : [];
    await beforeWrite();
    signal.throwIfAborted();
    db.transaction(() => {
      if (!db.run<[number,string,string,string]>("DELETE FROM search_jobs WHERE slot=? AND kind=? AND target=? AND ticket=?", [slot, kind, target, ticket]).changes) return;
      for (const {rowid} of stale.values()) {
        db.run<[number]>(`DELETE FROM search_words${slot} WHERE rowid=?`, [rowid]);
        db.run<[number]>(`DELETE FROM search_spans${slot} WHERE rowid=?`, [rowid]);
      }
      for (const {name, digest, words, positions} of next) {
        const {lastInsertRowid} = db.run<[string,string,string,string,Uint8Array]>(`INSERT INTO search_spans${slot}(kind,target,field,digest,positions) VALUES(?,?,?,?,?)`,
          [kind, target, name, digest, positions]);
        db.run<[number|bigint,string|null]>(`INSERT INTO search_words${slot}(rowid,words) VALUES(?,?)`, [lastInsertRowid, words]);
      }
    })();
  }
}
