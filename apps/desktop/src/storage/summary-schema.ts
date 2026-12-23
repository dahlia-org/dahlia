import type { Database } from "bun:sqlite";

export function migrateSummaryDocuments(db: Database) {
  db.transaction(() => {
    db.exec(`CREATE TABLE IF NOT EXISTS summary_documents(
      document TEXT PRIMARY KEY NOT NULL REFERENCES document_versions(id) ON DELETE CASCADE,
      payload TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS meeting_labels(
      meeting TEXT PRIMARY KEY NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
      description TEXT NOT NULL, tags TEXT NOT NULL, revision TEXT NOT NULL
    );`);
    for (const event of ["INSERT", "UPDATE", "DELETE"]) {
      const row = event === "DELETE" ? "old" : "new";
      db.exec(`CREATE TRIGGER IF NOT EXISTS search_meeting_labels_${event} AFTER ${event} ON meeting_labels BEGIN
        UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1;
        INSERT INTO search_jobs(slot,kind,target) SELECT slot,'meeting',${row}.meeting FROM search_generations WHERE true
          ON CONFLICT(slot,kind,target) DO UPDATE SET attempts=0,ticket=excluded.ticket;
      END`);
    }
    db.exec("PRAGMA user_version=81");
  })();
}
