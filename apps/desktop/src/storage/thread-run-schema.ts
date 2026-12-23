import type { Database } from "bun:sqlite";

export function migrateThreadReceipts(db:Database) {
  db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('thread_requests') WHERE name='receipt'").get()) {
      db.exec(`ALTER TABLE thread_requests ADD COLUMN receipt TEXT NOT NULL DEFAULT 'accepted'
        CHECK(receipt IN ('sending','accepted','declined','unknown'))`);
    }
    if (!db.query("SELECT 1 FROM pragma_table_info('thread_runs') WHERE name='context_digest'").get()) {
      db.exec(`ALTER TABLE thread_runs ADD COLUMN context_digest TEXT;
        ALTER TABLE thread_runs ADD COLUMN reply_position INTEGER;
        UPDATE thread_runs SET reply_position=(SELECT CASE WHEN role='assistant' AND thread_origin IS NULL THEN rowid END
          FROM messages WHERE thread=thread_runs.parent AND rowid>thread_runs.caller_through AND steer=0 ORDER BY rowid LIMIT 1)`);
    }
    db.exec(`CREATE INDEX IF NOT EXISTS thread_runs_attempt ON thread_runs(parent,attempt);
      CREATE INDEX IF NOT EXISTS thread_runs_incoming ON thread_runs(destination);
      CREATE INDEX IF NOT EXISTS thread_runs_anchor ON thread_runs(parent,coalesce(reply_position,caller_through));
      PRAGMA user_version=68`);
  })();
}

export function migrateThreadRuns(db:Database) {
  db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('thread_requests') WHERE name='run_id'").get()) {
      db.exec("ALTER TABLE thread_requests ADD COLUMN run_id TEXT");
    }
    if (!db.query("SELECT 1 FROM pragma_table_info('messages') WHERE name='thread_origin'").get()) {
      db.exec(`ALTER TABLE messages ADD COLUMN thread_origin TEXT CHECK(thread_origin IS NULL OR
        (role='user' AND thread_origin='request') OR (role='assistant' AND thread_origin IN ('answer','notice')));
        ALTER TABLE messages ADD COLUMN thread_run TEXT`);
    }
    db.exec(`CREATE TABLE IF NOT EXISTS thread_runs(
      id TEXT PRIMARY KEY NOT NULL, parent TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
      attempt TEXT NOT NULL, destination TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
      prompt TEXT NOT NULL, created INTEGER NOT NULL, started INTEGER, finished INTEGER, through INTEGER NOT NULL, caller_through INTEGER NOT NULL,
      connection TEXT NOT NULL, model TEXT NOT NULL, recipient TEXT NOT NULL,
      status TEXT NOT NULL DEFAULT 'queued' CHECK(status IN ('queued','running','completed','cancelled','failed','interrupted')),
      delivery TEXT NOT NULL CHECK(delivery IN ('none','pending','received','relaying','notified','held')),
      CHECK(destination<>parent)
    );
    CREATE INDEX IF NOT EXISTS thread_runs_origin ON thread_runs(parent,destination);
    CREATE INDEX IF NOT EXISTS thread_runs_queued ON thread_runs(destination) WHERE status='queued';
    CREATE INDEX IF NOT EXISTS thread_runs_pending ON thread_runs(status,delivery) WHERE status IN ('queued','running') OR delivery IN ('pending','relaying');
    CREATE INDEX IF NOT EXISTS thread_run_answers ON messages(thread_run) WHERE thread_origin='answer';
    PRAGMA user_version=66`);
  })();
}
