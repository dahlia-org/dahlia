import type { Database } from "bun:sqlite";
import { segmentFiles } from "./segments";
import { join } from "node:path";
import type { Utterance } from "../contract/api";

export function appendRevision(db: Database, recording: string, lines: Utterance[], created: number | null) {
  const id = crypto.randomUUID();
  db.run("INSERT OR IGNORE INTO transcripts(id, recording) VALUES (?, ?)", [crypto.randomUUID(), recording]);
  db.run(`INSERT INTO transcript_revisions(id, transcript, created)
          SELECT ?, id, ? FROM transcripts WHERE recording = ?`, [id, created, recording]);
  const insert = db.query("INSERT INTO transcript_segments VALUES (?, ?, ?, ?, ?, ?, ?)");
  lines.forEach((line, index) => insert.run(crypto.randomUUID(), id, index, line.source, line.startMs, line.endMs, line.text));
  db.run("UPDATE transcripts SET current_revision = ? WHERE recording = ?", [id, recording]);
}

export function migrate(db: Database, root: string) {
  const version = db.query<{user_version: number}, []>("PRAGMA user_version").get()!.user_version;
  if (version === 3) return;
  if (version === 2) {
    db.transaction(() => {
      db.exec("ALTER TABLE meetings ADD COLUMN note TEXT NOT NULL DEFAULT ''; PRAGMA user_version = 3;");
    })();
    return;
  }
  if (version > 3) throw new Error("このデータベースには新しいバージョンの Dahlia Bun が必要です。");

  db.transaction(() => {
    // Normalize both earlier prototypes before replacing their tables in one transaction.
    db.exec(`
      CREATE TABLE IF NOT EXISTS meetings(id TEXT PRIMARY KEY, title TEXT, created INTEGER, transcript TEXT);
      CREATE TABLE IF NOT EXISTS recordings(id TEXT PRIMARY KEY, meeting TEXT, created INTEGER, transcript TEXT);
      CREATE TABLE IF NOT EXISTS screenshots(id TEXT PRIMARY KEY, meeting TEXT, created INTEGER, jpeg BLOB);
      ALTER TABLE meetings RENAME TO legacy_meetings;
      ALTER TABLE recordings RENAME TO legacy_recordings;
      ALTER TABLE screenshots RENAME TO legacy_screenshots;

      CREATE TABLE workspaces(id TEXT PRIMARY KEY NOT NULL, personal INTEGER NOT NULL CHECK(personal IN (0,1)));
      CREATE UNIQUE INDEX personal_workspace ON workspaces(personal) WHERE personal=1;
      CREATE TABLE meetings(
        id TEXT PRIMARY KEY NOT NULL, workspace TEXT NOT NULL REFERENCES workspaces(id),
        title TEXT NOT NULL, created INTEGER NOT NULL, note TEXT NOT NULL DEFAULT ''
      );
      CREATE TABLE recordings(
        id TEXT PRIMARY KEY NOT NULL, meeting TEXT NOT NULL REFERENCES meetings(id),
        created INTEGER NOT NULL, started INTEGER, ended INTEGER,
        status TEXT NOT NULL CHECK(status IN ('recording','finished','interrupted','legacy')),
        UNIQUE(meeting,id)
      );
      CREATE TABLE audio_segments(
        id TEXT PRIMARY KEY NOT NULL, recording TEXT NOT NULL REFERENCES recordings(id),
        source TEXT NOT NULL CHECK(source IN ('mic','system')), ordinal INTEGER NOT NULL,
        filename TEXT NOT NULL, start_ms INTEGER, UNIQUE(recording,source,ordinal)
      );
      CREATE TABLE transcripts(
        id TEXT PRIMARY KEY NOT NULL, recording TEXT NOT NULL UNIQUE REFERENCES recordings(id),
        current_revision TEXT,
        FOREIGN KEY(id,current_revision) REFERENCES transcript_revisions(transcript,id)
      );
      CREATE TABLE transcript_revisions(
        id TEXT PRIMARY KEY NOT NULL, transcript TEXT NOT NULL REFERENCES transcripts(id),
        created INTEGER, UNIQUE(transcript,id)
      );
      CREATE TABLE transcript_segments(
        id TEXT PRIMARY KEY NOT NULL, revision TEXT NOT NULL REFERENCES transcript_revisions(id),
        ordinal INTEGER NOT NULL, source TEXT CHECK(source IN ('mic','system')),
        start_ms INTEGER, end_ms INTEGER, text TEXT NOT NULL, UNIQUE(revision,ordinal)
      );
      CREATE TABLE screenshots(
        id TEXT PRIMARY KEY NOT NULL, meeting TEXT NOT NULL REFERENCES meetings(id),
        created INTEGER NOT NULL, jpeg BLOB NOT NULL, recording TEXT, offset_ms INTEGER,
        FOREIGN KEY(meeting,recording) REFERENCES recordings(meeting,id)
      );
    `);
    const personal = crypto.randomUUID();
    db.run("INSERT INTO workspaces VALUES (?,1)", [personal]);
    db.run("INSERT INTO meetings(id,workspace,title,created) SELECT id, ?, title, created FROM legacy_meetings", [personal]);
    db.exec(`
      INSERT INTO recordings(id,meeting,created,status) SELECT id,meeting,created,'legacy' FROM legacy_recordings;
      INSERT INTO screenshots(id,meeting,created,jpeg) SELECT id,meeting,created,jpeg FROM legacy_screenshots;
    `);
    type Old = { id: string; created: number; transcript: string | null };
    const preserve = (id: string, text: string) =>
      appendRevision(db, id, [{ text, source: null, startMs: null, endMs: null }], null);
    for (const row of db.query<Old, []>("SELECT * FROM legacy_meetings").all()) {
      const migrated = db.query<Old, [string]>("SELECT * FROM legacy_recordings WHERE id = ?").get(row.id);
      if (!migrated && (row.transcript !== null || segmentFiles(join(root,row.id)).stems.size > 0)) {
        db.run("INSERT INTO recordings(id,meeting,created,status) VALUES (?,?,?,'legacy')", [row.id, row.id, row.created]);
      }
      if (row.transcript !== null && row.transcript !== migrated?.transcript) preserve(row.id, row.transcript);
    }
    for (const row of db.query<Old, []>("SELECT * FROM legacy_recordings").all()) {
      if (row.transcript !== null) preserve(row.id, row.transcript);
    }
    db.exec(`
      DROP TABLE legacy_screenshots;
      DROP TABLE legacy_recordings;
      DROP TABLE legacy_meetings;
      CREATE INDEX recordings_by_meeting ON recordings(meeting,created);
      CREATE INDEX shots_by_meeting ON screenshots(meeting,created);
      PRAGMA user_version = 3;
    `);
  })();
}
