import type { Database } from "bun:sqlite";

export function migrateDelegationTimeline(db:Database) {
  db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('delegated_tasks') WHERE name='anchor'").get()) {
      db.exec(`ALTER TABLE delegated_tasks ADD COLUMN anchor INTEGER;
        ALTER TABLE delegated_tasks ADD COLUMN started INTEGER;
        ALTER TABLE delegated_tasks ADD COLUMN finished INTEGER;
        UPDATE delegated_tasks SET anchor=(SELECT rowid FROM messages WHERE thread=delegated_tasks.parent
          AND unread_reply=delegated_tasks.attempt AND role='assistant' AND thread_origin IS NULL LIMIT 1)`);
    }
    db.exec(`CREATE INDEX IF NOT EXISTS delegated_by_anchor ON delegated_tasks(parent,anchor);
      PRAGMA user_version=69`);
  })();
}

export function migrateDelegations(db:Database) {
  db.transaction(()=>db.exec(`
    CREATE TABLE IF NOT EXISTS run_budgets(
      parent TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE, attempt TEXT NOT NULL,
      used INTEGER NOT NULL CHECK(used BETWEEN 1 AND 12), PRIMARY KEY(parent,attempt)
    );
    CREATE TABLE IF NOT EXISTS delegated_tasks(
      id TEXT PRIMARY KEY NOT NULL, parent TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
      attempt TEXT NOT NULL, request TEXT NOT NULL, signature TEXT NOT NULL,
      agent TEXT REFERENCES agents(id) ON DELETE CASCADE, agentRevision INTEGER,
      title TEXT NOT NULL, prompt TEXT NOT NULL, created INTEGER NOT NULL,
      provider TEXT NOT NULL, model TEXT NOT NULL, thinking TEXT, connection TEXT NOT NULL,
      recipientProvider TEXT NOT NULL, recipientModel TEXT NOT NULL, recipientThinking TEXT,
      status TEXT NOT NULL DEFAULT 'queued' CHECK(status IN ('queued','running','completed','failed','cancelled','interrupted')),
      delivery TEXT NOT NULL DEFAULT 'pending' CHECK(delivery IN ('pending','received','relaying','notified','held')),
      body TEXT, summary TEXT, UNIQUE(parent,attempt,request)
    );
    CREATE INDEX IF NOT EXISTS delegated_by_parent ON delegated_tasks(parent,created);
    CREATE INDEX IF NOT EXISTS delegated_queue ON delegated_tasks(created) WHERE delivery='pending';
    PRAGMA user_version=59`))();
}
