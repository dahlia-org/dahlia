import type { Database } from "bun:sqlite";

export function migrateWorkerInputs(db:Database) {
  db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('tasks') WHERE name='runToken'").get()) {
      db.exec("ALTER TABLE tasks ADD COLUMN runToken TEXT");
    }
    if (!db.query("SELECT 1 FROM pragma_table_info('worker_dispatches') WHERE name='steerState'").get()) {
      db.exec(`ALTER TABLE worker_dispatches ADD COLUMN steerState TEXT CHECK(steerState IN ('sending','reopening','consumed'));
        ALTER TABLE worker_dispatches ADD COLUMN steerText TEXT`);
    }
    db.exec(`CREATE TABLE IF NOT EXISTS worker_queue(
      runId TEXT PRIMARY KEY NOT NULL, task TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
      prompt TEXT NOT NULL, created INTEGER NOT NULL, provider TEXT NOT NULL, model TEXT NOT NULL,
      connection TEXT NOT NULL, events TEXT CHECK(events IS NULL OR json_valid(events))
    );
    CREATE INDEX IF NOT EXISTS worker_queue_task ON worker_queue(task);
    CREATE TRIGGER IF NOT EXISTS preserve_later_worker_resolution AFTER UPDATE OF resolution ON tasks
      WHEN OLD.resolution IS NOT NEW.resolution
      BEGIN UPDATE worker_dispatches SET steerState='sending' WHERE task=NEW.id AND steerState='reopening'; END;
    CREATE TRIGGER IF NOT EXISTS release_worker_input_text AFTER UPDATE OF status ON tasks
      WHEN NEW.status IN ('completed','failed','cancelled')
      BEGIN UPDATE worker_dispatches SET steerText=NULL WHERE task=NEW.id AND steerText IS NOT NULL; END;
    PRAGMA user_version=62`);
  })();
}
