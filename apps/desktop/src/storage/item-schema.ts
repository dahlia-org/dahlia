import type { Database } from "bun:sqlite";

export function migrateInboxItems(db:Database) {
  db.transaction(()=>db.exec(`
    CREATE TABLE IF NOT EXISTS agent_items(
      id TEXT PRIMARY KEY NOT NULL, agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
      task TEXT REFERENCES tasks(id) ON DELETE SET NULL, created INTEGER NOT NULL, updated INTEGER NOT NULL,
      kind TEXT NOT NULL CHECK(kind IN ('question','report','suggestion')),
      title TEXT NOT NULL, body TEXT NOT NULL, options TEXT NOT NULL, recommended INTEGER,
      status TEXT NOT NULL DEFAULT 'open' CHECK(status IN ('open','done','dismissed')),
      revision INTEGER NOT NULL DEFAULT 1, answer TEXT, responseEvent TEXT UNIQUE, handled INTEGER,
      attempt TEXT NOT NULL, signature TEXT NOT NULL, UNIQUE(agent,attempt,signature)
    );
    CREATE INDEX IF NOT EXISTS agent_item_feed ON agent_items(agent,status,created DESC,id DESC);
    CREATE INDEX IF NOT EXISTS global_item_feed ON agent_items(status,created DESC,id DESC);
    CREATE INDEX IF NOT EXISTS pending_item_answers ON agent_items(agent,updated) WHERE responseEvent IS NOT NULL AND handled IS NULL;
    CREATE TABLE IF NOT EXISTS intake_decisions(
      task TEXT PRIMARY KEY NOT NULL REFERENCES intake_items(task) ON DELETE CASCADE, handled INTEGER NOT NULL
    );
    PRAGMA user_version=60`))();
}

export function migrateTaskInputs(db:Database) {
  db.transaction(()=>db.exec(`
    CREATE TABLE IF NOT EXISTS task_event_inputs(
      task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
      runNumber INTEGER NOT NULL, events TEXT NOT NULL CHECK(json_valid(events))
    );
    CREATE TRIGGER IF NOT EXISTS discard_task_inputs AFTER UPDATE OF status ON tasks
      WHEN NEW.status IN ('failed','cancelled','completed')
      BEGIN DELETE FROM task_event_inputs WHERE task=NEW.id; END;
    PRAGMA user_version=61`))();
}
