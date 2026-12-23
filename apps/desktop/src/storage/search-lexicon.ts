import type { Database } from "bun:sqlite";
import type { DocumentKind, IndexSlot } from "./search-schema";
import type { IndexedField } from "./search-sources";
import { digestText, encodeWord, partitions, postingBytes } from "./search-projection";

type Row = {kind: DocumentKind; target: string; field: IndexedField; digest: string; span: Uint8Array};
type Hits = {digest: string; start: number; end: number; first: number; counts: number[]};
export type SearchScope = "all" | "published" | "images";

export class LexicalMatches {
  private fields = new Map<string, Hits>();
  constructor(readonly size: number) {}

  add(row: Row, index: number) {
    if (row.span.byteLength !== postingBytes) return;
    const span = new DataView(row.span.buffer, row.span.byteOffset, postingBytes);
    const start = span.getUint32(0, true), end = span.getUint32(4, true);
    const key = `${row.field}:${row.target}`;
    let hits = this.fields.get(key);
    if (!hits) {
      hits = {digest: row.digest, start, end, first: index, counts: new Array(this.size).fill(0)};
      this.fields.set(key, hits);
    } else if (hits.first === index && start < hits.start) {
      hits.start = start;
      hits.end = end;
    }
    hits.counts[index]! += span.getUint32(8, true);
  }

  lookup(id: string, field: IndexedField, text: string | null) {
    const hits = this.fields.get(`${field}:${id}`);
    if (!hits || !text || hits.digest !== digestText(text)) return;
    const {start, end} = hits;
    const bytes = Buffer.from(text);
    if (start >= end || end > bytes.length) return;
    return {counts: hits.counts, text, index: bytes.toString("utf8", 0, start).length, term: bytes.toString("utf8", start, end)};
  }
}

export async function lexicalMatches(db: Database, slot: IndexSlot, words: string[], scope: SearchScope, check: () => void) {
  const results = new LexicalMatches(words.length);
  const filter = scope === "published" ? "s.kind='meeting' AND s.field IN ('title','event','labels','summary')"
    : scope === "images" ? "s.kind='image'" : "1";
  const query = db.query<Row, [string, string]>(`SELECT s.kind,s.target,s.field,s.digest,
    substr(s.positions,v.offset*${postingBytes}+1,${postingBytes}) span
    FROM search_vocab${slot} v JOIN search_spans${slot} s ON s.id=v.doc
    WHERE v.term>=? AND v.term<? AND ${filter}`);
  let deadline = performance.now() + 4;
  for (const [index, word] of words.entries()) {
    const encoded = encodeWord(word);
    const end = index === words.length - 1 ? "g" : "!";
    let found = false;
    for (const partition of partitions) {
      if (performance.now() >= deadline) {
        await Bun.sleep(0);
        deadline = performance.now() + 4;
      }
      check();
      const prefix = partition + encoded;
      const rows = query.all(prefix, prefix + end);
      if (rows.length) found = true;
      for (const row of rows) results.add(row, index);
    }
    if (!found) return;
  }
  check();
  return results;
}
