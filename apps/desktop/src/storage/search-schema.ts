import type { Database } from "bun:sqlite";
import type { DictionarySelection } from "../contract/search-dictionary";

export type IndexSlot = 0 | 1;
export type DocumentKind = "meeting" | "project" | "image";
export const sources = [
  ["meetings", "id", "meeting", "title,note"], ["calendar_links", "meeting", "meeting", "title"],
  ["meeting_info", "meeting", "meeting", "participants"], ["documents", "meeting", "meeting", "current"],
  ["projects", "id", "project", "name"], ["screenshots", "id", "image", "meeting"],
  ["shot_info", "shot", "image", "caption,hidden"], ["shot_edits", "shot", "image", "recognized_text"],
] as const;

export function createSearchTriggers(db: Database) {
  for (const [table, key, kind, fields] of sources) {
    for (const event of ["INSERT", `UPDATE OF ${fields}`, "DELETE"]) {
      const row = event === "DELETE" ? "old" : "new";
      db.exec(`CREATE TRIGGER search_${table}_${event.split(" ")[0]} AFTER ${event} ON ${table}
        BEGIN INSERT INTO search_jobs(slot,kind,target)
          SELECT slot,'${kind}',${row}.${key} FROM search_generations WHERE true
          ON CONFLICT(slot,kind,target) DO UPDATE SET attempts=0,ticket=excluded.ticket; END`);
    }
  }
  for (const [table, , , fields] of sources) {
    const extra = table === "meeting_info" ? ",trashed" : table === "calendar_links" ? ",series,participants" : "";
    for (const event of ["INSERT", `UPDATE OF ${fields}${extra}`, "DELETE"]) {
      const name = `revision_${table}_${event.split(" ")[0]}`;
      db.exec(`CREATE TRIGGER ${name} AFTER ${event} ON ${table}
        BEGIN UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1; END`);
    }
  }
  for (const event of ["INSERT", "UPDATE", "DELETE"]) {
    const row = event === "DELETE" ? "old" : "new";
    db.exec(`CREATE TRIGGER search_meeting_labels_${event} AFTER ${event} ON meeting_labels BEGIN
      UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1;
      INSERT INTO search_jobs(slot,kind,target) SELECT slot,'meeting',${row}.meeting FROM search_generations WHERE true
        ON CONFLICT(slot,kind,target) DO UPDATE SET attempts=0,ticket=excluded.ticket;
    END`);
  }
}

export function discardIndex(db: Database, slot: IndexSlot) {
  db.run<[number]>("DELETE FROM search_generations WHERE slot=?", [slot]);
  db.exec(`DROP TABLE IF EXISTS search_vocab${slot}; DROP TABLE IF EXISTS search_words${slot}; DROP TABLE IF EXISTS search_spans${slot}`);
}

export function initializeIndex(db: Database, slot: IndexSlot, selection: DictionarySelection, active: boolean) {
  db.transaction(() => {
    discardIndex(db, slot);
    db.exec(`CREATE VIRTUAL TABLE search_words${slot} USING fts5(words,tokenize='ascii',content='',contentless_delete=1);
      CREATE VIRTUAL TABLE search_vocab${slot} USING fts5vocab(search_words${slot},'instance');
      CREATE TABLE search_spans${slot}(id INTEGER PRIMARY KEY,kind TEXT NOT NULL,target TEXT NOT NULL,field TEXT NOT NULL,
        digest TEXT NOT NULL,positions BLOB NOT NULL,UNIQUE(kind,target,field)) STRICT;`);
    db.run(`INSERT INTO search_words${slot}(search_words${slot},rank) VALUES('secure-delete',1)`);
    db.run<[number|null,number,string|null,string|null]>("INSERT INTO search_generations VALUES(?,?,?,?)", [slot, Number(active), selection.system, selection.user]);
    for (const [table, key, kind] of sources) {
      if (key === "id") db.run<[number,string]>(`INSERT INTO search_jobs(slot,kind,target) SELECT ?,?,id FROM ${table}`, [slot, kind]);
    }
  })();
}
