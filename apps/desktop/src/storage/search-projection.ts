import type { Database } from "bun:sqlite";
import type { SearchAnalyzer } from "../contract/search-dictionary";
import type { DocumentKind, IndexSlot } from "./search-schema";
import { indexSource } from "./search-sources";

type Job = {kind: DocumentKind; target: string; ticket: string};
type Field = {name: string; digest: string; words: string; positions: Uint8Array};

export const digestText = (text: string) => new Bun.CryptoHasher("sha256").update(text).digest("hex");
export const partitions = Array.from({length: 32}, (_, index) => index.toString(16).padStart(2, "0"));
export const postingBytes = 3 * Uint32Array.BYTES_PER_ELEMENT;
export const encodeWord = (word: string) => Buffer.from(word).toString("hex");

function* chunks(text: string) {
  const size = 8192;
  for (let start = 0; start < text.length;) {
    let end = Math.min(start + size, text.length);
    if (end < text.length) {
      const boundary = text.lastIndexOf("\n", end - 1);
      if (boundary > start + size / 2) end = boundary + 1;
      else if (text.charCodeAt(end) >= 0xdc00 && text.charCodeAt(end) <= 0xdfff) end--;
    }
    yield text.slice(start, end);
    start = end;
  }
}

async function analyze(name: string, text: string, digest: string, partition: string, analyzer: SearchAnalyzer, signal: AbortSignal): Promise<Field> {
  const words = new Map<string, number>();
  const offsets: number[] = [];
  let base = 0;
  for (const chunk of chunks(text)) {
    const [tokens] = await analyzer.tokenize([chunk], signal);
    const length = Buffer.byteLength(chunk);
    for (const {word, start, end} of tokens!) {
      if (!word || start < 0 || end <= start || end > length) continue;
      const existing = words.get(word);
      if (existing !== undefined) offsets[existing + 2]!++;
      else {
        words.set(word, offsets.length);
        offsets.push(base + start, base + end, 1);
      }
    }
    base += length;
  }
  const terms = Array.from(words.keys(), word => partition + encodeWord(word));
  return {name, digest, words: terms.join(" "), positions: new Uint8Array(Uint32Array.from(offsets).buffer)};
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
    return this.db.query<{remaining: number; failed: number}, [number]>(`SELECT count(*) remaining,
      count(*) FILTER(WHERE attempts>=5) failed FROM search_jobs WHERE slot=?`).get(this.slot)!;
  }

  failed(scope: "all" | "published" | "images") {
    const filter = scope === "published" ? "kind='meeting'" : scope === "images" ? "kind='image'" : "kind<>'image'";
    return !!this.db.query(`SELECT 1 FROM search_jobs WHERE slot=? AND attempts>=5 AND ${filter} LIMIT 1`).get(this.slot);
  }

  retry(job: Job) {
    this.db.run("UPDATE search_jobs SET attempts=attempts+1 WHERE slot=? AND kind=? AND target=? AND ticket=?",
      [this.slot, job.kind, job.target, job.ticket]);
  }

  async update(job: Job, load: () => Promise<SearchAnalyzer>, signal: AbortSignal, beforeWrite: () => Promise<void>) {
    const {db, slot} = this;
    const {kind, target, ticket} = job;
    const partition = partitions[Number(Bun.SHA256.hash(target)[0]) % partitions.length]!;
    const previous = db.query<{rowid: number; field: string; digest: string}, [string, string]>(
      `SELECT id AS rowid,field,digest FROM search_spans${slot} WHERE kind=? AND target=?`).all(kind, target);
    const stale = new Map(previous.map(row => [row.field, row]));
    const next: Field[] = [];
    for (const [name, text] of Object.entries(indexSource(db, kind, target) ?? {})) {
      if (!text) continue;
      const digest = digestText(text);
      if (stale.get(name)?.digest === digest) stale.delete(name);
      else next.push(await analyze(name, text, digest, partition, await load(), signal));
    }
    await beforeWrite();
    signal.throwIfAborted();
    db.transaction(() => {
      if (!db.run("DELETE FROM search_jobs WHERE slot=? AND kind=? AND target=? AND ticket=?", [slot, kind, target, ticket]).changes) return;
      for (const {rowid} of stale.values()) {
        db.run(`DELETE FROM search_words${slot} WHERE rowid=?`, [rowid]);
        db.run(`DELETE FROM search_spans${slot} WHERE rowid=?`, [rowid]);
      }
      for (const {name, digest, words, positions} of next) {
        const {lastInsertRowid} = db.run(`INSERT INTO search_spans${slot}(kind,target,field,digest,positions) VALUES(?,?,?,?,?)`,
          [kind, target, name, digest, positions]);
        db.run(`INSERT INTO search_words${slot}(rowid,words) VALUES(?,?)`, [lastInsertRowid, words]);
      }
    })();
  }
}
