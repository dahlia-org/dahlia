import type { Database } from "bun:sqlite";

export function migrateIntakeToolLog(db:Database) {
  db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('intake_sources') WHERE name='keepToolDetails'").get()) {
      db.exec("ALTER TABLE intake_sources ADD COLUMN keepToolDetails INTEGER NOT NULL DEFAULT 0 CHECK(keepToolDetails IN (0,1))");
    }
    db.exec(`CREATE TABLE IF NOT EXISTS intake_tool_calls(
      run TEXT NOT NULL REFERENCES intake_runs(id) ON DELETE CASCADE, ordinal INTEGER NOT NULL,
      name TEXT NOT NULL, failed INTEGER NOT NULL, input TEXT, result TEXT,
      inputTruncated INTEGER NOT NULL, resultTruncated INTEGER NOT NULL, PRIMARY KEY(run,ordinal)
    );
    PRAGMA user_version=54`);
  })();
}

export function migrateIntakeBindings(db:Database) {
  db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('intake_sources') WHERE name='packageKey'").get()) db.exec(`
      ALTER TABLE intake_sources ADD COLUMN packageKey TEXT;
      ALTER TABLE intake_sources ADD COLUMN bindingState TEXT CHECK(
        (packageKey IS NULL AND bindingState IS NULL) OR
        (packageKey IS NOT NULL AND bindingState IS NOT NULL AND bindingState IN ('assigned','unbound','retired')
          AND (bindingState='assigned' OR enabled=0))
      );`);
    db.exec(`CREATE UNIQUE INDEX IF NOT EXISTS intake_binding ON intake_sources(agent,packageKey)
      WHERE bindingState IN ('assigned','unbound'); PRAGMA user_version=52`);
  })();
}

export function migrateIntake(db:Database) {
  db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS intake_sources(
    id TEXT PRIMARY KEY NOT NULL, agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
    connection TEXT NOT NULL, rule TEXT NOT NULL, destination TEXT NOT NULL, revision INTEGER NOT NULL DEFAULT 1,
    enabled INTEGER NOT NULL CHECK(enabled IN (0,1)), due INTEGER NOT NULL, since INTEGER
  );
  CREATE INDEX IF NOT EXISTS intake_due ON intake_sources(enabled,due);
  CREATE INDEX IF NOT EXISTS intake_owner ON intake_sources(agent);
  CREATE TABLE IF NOT EXISTS intake_runs(
    id TEXT PRIMARY KEY NOT NULL, source TEXT NOT NULL REFERENCES intake_sources(id) ON DELETE CASCADE,
    started INTEGER NOT NULL, since INTEGER NOT NULL, finished INTEGER, status TEXT NOT NULL,
    observed INTEGER NOT NULL DEFAULT 0, added INTEGER NOT NULL DEFAULT 0,
    prompt TEXT NOT NULL, response TEXT NOT NULL DEFAULT '', destination TEXT NOT NULL
  );
  CREATE INDEX IF NOT EXISTS intake_history ON intake_runs(source,started DESC);
  CREATE UNIQUE INDEX IF NOT EXISTS intake_active ON intake_runs((1)) WHERE finished IS NULL;
  CREATE TABLE IF NOT EXISTS intake_items(
    source TEXT NOT NULL REFERENCES intake_sources(id) ON DELETE CASCADE,
    itemKey TEXT NOT NULL, task TEXT NOT NULL UNIQUE REFERENCES tasks(id) ON DELETE CASCADE,
    topic TEXT, reference TEXT, occurred INTEGER NOT NULL, url TEXT, PRIMARY KEY(source,itemKey)
  );
  PRAGMA user_version=51`))();
}
