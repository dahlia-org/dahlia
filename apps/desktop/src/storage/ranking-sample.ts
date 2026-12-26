import type { Database } from "bun:sqlite";
import type { RankingSample } from "../contract/search-benchmark";
import { normalizeSearch } from "../contract/search";
import { readSearchFields, searchBatches } from "./meeting-search";
import { sampleLimit, type SampleMeeting } from "./search-judgments";

type SavedSample = {info: RankingSample; ids: string[]; fingerprint: string};
type Row = {generated: number; meetings: string; queries: number; fingerprint: string};
const excerptLimit = 512;

export class RankingSamples {
  constructor(private db: Database, private workspace: string) {}

  read(): SavedSample | null {
    const row = this.db.query<Row, [string]>("SELECT * FROM ranking_samples WHERE workspace=?").get(this.workspace);
    if (!row) return null;
    let ids:unknown;
    try { ids=JSON.parse(row.meetings); } catch { return null; }
    if (!Array.isArray(ids) || !ids.length || ids.length > sampleLimit || new Set(ids).size!==ids.length || !ids.every(id => typeof id === "string" && id.length>0)) return null;
    return {ids, fingerprint: row.fingerprint, info: {generatedAt: row.generated, meetings: ids.length, queries: row.queries}};
  }

  save({ids, fingerprint, info}: SavedSample) {
    this.db.run<[string,number,string,number,string]>(`INSERT OR REPLACE INTO ranking_samples(workspace,generated,meetings,queries,fingerprint) VALUES (?,?,?,?,?)`,
      [this.workspace, info.generatedAt, JSON.stringify(ids), info.queries, fingerprint]);
  }

  clear() { this.db.run<[string]>("DELETE FROM ranking_samples WHERE workspace=?", [this.workspace]); }

  private recent() {
    const ids: string[] = [];
    for (const rows of searchBatches(this.db, this.workspace)) {
      ids.push(...rows.map(row => row.id));
      if (ids.length >= sampleLimit) break;
    }
    return ids.slice(0, sampleLimit);
  }

  *collect(ids = this.recent()) {
    const samples: SampleMeeting[] = [];
    const active = this.db.query<{id:string}, [string,string]>(`SELECT m.id FROM meetings m
      LEFT JOIN meeting_info i ON i.meeting=m.id WHERE m.workspace=? AND m.id=? AND coalesce(i.trashed,0)=0`);
    for (const id of ids) {
      const meeting = active.get(this.workspace, id);
      if (!meeting) return null;
      const fields: SampleMeeting["fields"] = {};
      yield* readSearchFields(this.db, meeting, {
        add(field, text) {
          if (!text || (fields[field]?.length ?? 0) >= excerptLimit) return;
          const snippet = normalizeSearch(text.slice(0, excerptLimit));
          fields[field] = (fields[field] ? `${fields[field]} ${snippet}` : snippet).slice(0, excerptLimit);
        },
      });
      samples.push({id, fields});
      yield;
    }
    return samples;
  }
}
