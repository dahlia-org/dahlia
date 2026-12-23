import type { Database } from "bun:sqlite";
import type { DictionarySelection } from "../contract/search-dictionary";

export type IndexSlot = 0 | 1;
export type DocumentKind = "meeting" | "project" | "image";
const sources = [
  ["meetings", "id", "meeting", "title,note"], ["calendar_links", "meeting", "meeting", "title"],
  ["meeting_info", "meeting", "meeting", "participants"], ["documents", "meeting", "meeting", "current"],
  ["projects", "id", "project", "name"], ["screenshots", "id", "image", "meeting"],
  ["shot_info", "shot", "image", "caption,hidden"], ["shot_edits", "shot", "image", "recognized_text"],
] as const;

export function migrateSearchIndex(db: Database) {
  db.transaction(() => {
    db.exec(`CREATE TABLE IF NOT EXISTS search_generations(
      slot INTEGER PRIMARY KEY CHECK(slot IN (0,1)), active INTEGER NOT NULL, system TEXT, user TEXT
    );
    CREATE UNIQUE INDEX IF NOT EXISTS current_search_generation ON search_generations(active) WHERE active=1;
    CREATE TABLE IF NOT EXISTS search_preference(id INTEGER PRIMARY KEY CHECK(id=1), system TEXT);
    CREATE TABLE IF NOT EXISTS search_jobs(
      slot INTEGER NOT NULL REFERENCES search_generations(slot) ON DELETE CASCADE,
      kind TEXT NOT NULL, target TEXT NOT NULL, ticket TEXT NOT NULL DEFAULT (hex(randomblob(8))),
      attempts INTEGER NOT NULL DEFAULT 0, UNIQUE(slot,kind,target)
    );
    CREATE INDEX IF NOT EXISTS pending_search ON search_jobs(slot,attempts);`);
    for (const [table, key, kind, fields] of sources) {
      for (const event of ["INSERT", `UPDATE OF ${fields}`, "DELETE"]) {
        const row = event === "DELETE" ? "old" : "new";
        db.exec(`CREATE TRIGGER IF NOT EXISTS search_${table}_${event.split(" ")[0]} AFTER ${event} ON ${table}
          BEGIN INSERT INTO search_jobs(slot,kind,target)
            SELECT slot,'${kind}',${row}.${key} FROM search_generations WHERE true
            ON CONFLICT(slot,kind,target) DO UPDATE SET attempts=0,ticket=excluded.ticket; END`);
      }
    }
    db.exec("PRAGMA user_version=76");
  })();
}

export function migrateSearchPostings(db: Database) {
  db.transaction(() => {
    const active = db.query<DictionarySelection & {slot: IndexSlot}, []>("SELECT slot,system,user FROM search_generations WHERE active=1").get();
    if (active) initializeIndex(db, active.slot, active, true);
    db.exec(`CREATE TABLE IF NOT EXISTS search_revision(id INTEGER PRIMARY KEY CHECK(id=1), value INTEGER NOT NULL);
      INSERT OR IGNORE INTO search_revision(id,value) VALUES(1,0);`);
    db.exec("PRAGMA user_version=77");
  })();
}

export function migrateSearchRevisions(db: Database) {
  db.transaction(() => {
    if (!db.query("SELECT 1 FROM pragma_table_info('search_revision') WHERE name='source'").get()) {
      db.exec("ALTER TABLE search_revision ADD COLUMN source INTEGER NOT NULL DEFAULT 0");
    }
    db.exec(`DROP TRIGGER IF EXISTS revision_search_jobs_INSERT;
      DROP TRIGGER IF EXISTS revision_search_jobs_UPDATE;
      CREATE TRIGGER IF NOT EXISTS revision_search_jobs_DELETE AFTER DELETE ON search_jobs
        WHEN EXISTS(SELECT 1 FROM search_generations WHERE slot=old.slot AND active=1)
        BEGIN UPDATE search_revision SET value=value+1 WHERE id=1; END`);
    const changes = [
      ...sources.map(([table, , , fields]) => [table, fields] as const),
      ["meeting_projects", "meeting,project"],
    ] as const;
    for (const [table, fields] of changes) {
      const extra = table === "meeting_info" ? ",trashed" : table === "calendar_links" ? ",series,participants" : "";
      for (const event of ["INSERT", `UPDATE OF ${fields}${extra}`, "DELETE"]) {
        const name = `revision_${table}_${event.split(" ")[0]}`;
        db.exec(`DROP TRIGGER IF EXISTS ${name}; CREATE TRIGGER ${name} AFTER ${event} ON ${table}
          BEGIN UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1; END`);
      }
    }
    db.exec(`DROP TRIGGER IF EXISTS revision_search_generations_UPDATE;
      CREATE TRIGGER revision_search_generations_UPDATE AFTER UPDATE OF active ON search_generations
        BEGIN UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1; END;
      PRAGMA user_version=78`);
  })();
}

export function discardIndex(db: Database, slot: IndexSlot) {
  db.run("DELETE FROM search_generations WHERE slot=?", [slot]);
  db.exec(`DROP TABLE IF EXISTS search_vocab${slot}; DROP TABLE IF EXISTS search_words${slot}; DROP TABLE IF EXISTS search_spans${slot}`);
}

export function initializeIndex(db: Database, slot: IndexSlot, selection: DictionarySelection, active: boolean) {
  db.transaction(() => {
    discardIndex(db, slot);
    db.exec(`CREATE VIRTUAL TABLE search_words${slot} USING fts5(words,tokenize='ascii',content='',contentless_delete=1);
      INSERT INTO search_words${slot}(search_words${slot},rank) VALUES('secure-delete',1);
      CREATE VIRTUAL TABLE search_vocab${slot} USING fts5vocab(search_words${slot},'instance');
      CREATE TABLE search_spans${slot}(id INTEGER PRIMARY KEY,kind TEXT NOT NULL,target TEXT NOT NULL,field TEXT NOT NULL,
        digest TEXT NOT NULL,positions BLOB NOT NULL,UNIQUE(kind,target,field));`);
    db.run("INSERT INTO search_generations VALUES(?,?,?,?)", [slot, Number(active), selection.system, selection.user]);
    for (const [table, key, kind] of sources) {
      if (key === "id") db.run(`INSERT INTO search_jobs(slot,kind,target) SELECT ?,?,id FROM ${table}`, [slot, kind]);
    }
  })();
}
