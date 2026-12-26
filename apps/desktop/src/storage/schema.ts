import { bindSkillFolders } from "./skill-folders";
import type { Database } from "bun:sqlite";
import { segmentFiles } from "./segments";
import { join } from "node:path";
import type { Utterance } from "../contract/media";
import { migrateIntake, migrateIntakeBindings, migrateIntakeToolLog } from "./intake-schema";
import { migrateAgentModels, migrateModelChoices } from "./agent-model";
import { migrateDelegations, migrateDelegationTimeline } from "./delegation-schema";
import { migrateInboxItems, migrateTaskInputs } from "./item-schema";
import { migrateWorkerInputs } from "./worker-input-schema";
import { migrateRecordingSignals, migrateSignalWaits } from "./recording-signals";
import { migrateSummaryDocuments } from "./summary-schema";
import { migrateThreadReceipts, migrateThreadRuns } from "./thread-run-schema";
import { migrateChatRestarts } from "./chat-restarts";
import { migrateChatWork } from "./chat-work";
import { migrateSignalTasks } from "./signal-tasks";
import { migrateSearchIndex, migrateSearchPostings, migrateSearchRevisions } from "./search-schema";
import { migrateImageJobs } from "./image-jobs";

export function appendRevision(db: Database, recording: string, lines: Utterance[], created: number | null) {
  const id = crypto.randomUUID();
  db.run("INSERT OR IGNORE INTO transcripts(id, recording) VALUES (?, ?)", [crypto.randomUUID(), recording]);
  db.run(`INSERT INTO transcript_revisions(id, transcript, created)
          SELECT ?, id, ? FROM transcripts WHERE recording = ?`, [id, created, recording]);
  const insert = db.query("INSERT INTO transcript_segments VALUES (?, ?, ?, ?, ?, ?, ?)");
  lines.forEach((line, index) => insert.run(crypto.randomUUID(), id, index, line.source, line.startMs, line.endMs, line.text));
  db.run("UPDATE transcripts SET current_revision = ? WHERE recording = ?", [id, recording]);
  return id;
}

export function migrate(db: Database, root: string) {
  const version = db.query<{user_version: number}, []>("PRAGMA user_version").get()!.user_version;
  if (version > 94) throw new Error("このデータベースには新しいバージョンの Dahlia Bun が必要です。");
  if (version === 94) return;
  if (version < 22) migratePreferencesAndTasks(db, root, version);
  if (version < 27) migrateAutomation(db, version);
  if (version < 28) db.transaction(() => db.exec(`CREATE TABLE IF NOT EXISTS agent_packages(
    agent TEXT PRIMARY KEY NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
    definition TEXT NOT NULL, assets TEXT NOT NULL, instructions TEXT NOT NULL
  ); PRAGMA user_version=28`))();
  if (version < 29) db.transaction(() => {
    if (!db.query("SELECT 1 FROM pragma_table_info('tasks') WHERE name='placement'").get()) db.exec(`
      ALTER TABLE tasks ADD COLUMN placement TEXT NOT NULL DEFAULT 'active'
        CHECK(placement IN ('active','settled','continued','settling'));
      ALTER TABLE tasks ADD COLUMN searchGrant TEXT;
      ALTER TABLE agents ADD COLUMN workerDenied TEXT NOT NULL DEFAULT '[]';
      UPDATE tasks SET placement=CASE
        WHEN EXISTS (SELECT 1 FROM messages WHERE thread=tasks.thread AND task IS NULL) THEN 'continued'
        WHEN status='completed' AND notice IN ('report','dismissed') AND EXISTS (
          SELECT 1 FROM threads WHERE id=tasks.thread AND archived=0) THEN 'settled'
        ELSE 'active' END WHERE thread IS NOT NULL;
    `);
    db.exec("PRAGMA user_version=29");
  })();
  if (version < 30) db.transaction(() => {
    if (!db.query("SELECT 1 FROM pragma_table_info('schedules') WHERE name='name'").get()) {
      db.exec("ALTER TABLE schedules ADD COLUMN name TEXT NOT NULL DEFAULT ''");
    }
    db.exec("PRAGMA user_version=30");
  })();
  if (version < 31) db.transaction(()=>{
    db.exec(`CREATE TABLE IF NOT EXISTS schedule_clocks(
      schedule TEXT PRIMARY KEY NOT NULL REFERENCES schedules(id) ON DELETE CASCADE,
      zone TEXT NOT NULL, anchor INTEGER NOT NULL, lastDay INTEGER
    )`);
    db.run(`INSERT OR IGNORE INTO schedule_clocks(schedule,zone,anchor)
      SELECT id,'',min(due-1,?) FROM schedules WHERE due IS NOT NULL AND trigger<>'interval'`,[Date.now()]);
    db.exec("PRAGMA user_version=31");
  })();
  if (version < 32) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS worker_dispatches(
    origin TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
    request TEXT NOT NULL, signature TEXT NOT NULL, task TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
    PRIMARY KEY(origin,request)
  );
  CREATE INDEX IF NOT EXISTS dispatched_tasks ON worker_dispatches(task);
  PRAGMA user_version=32`))();
  if (version < 33) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS agent_reminders(
    id TEXT PRIMARY KEY NOT NULL, agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
    due INTEGER NOT NULL, note TEXT NOT NULL, UNIQUE(agent,due,note)
  );
  CREATE INDEX IF NOT EXISTS agent_reminders_due ON agent_reminders(due);
  PRAGMA user_version=33`))();
  if (version < 34) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS thread_models(
    thread TEXT PRIMARY KEY NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
    provider TEXT NOT NULL, model TEXT NOT NULL, thinking TEXT
  ); PRAGMA user_version=34`))();
  if (version < 35) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('messages') WHERE name='fresh_session'").get()) {
      db.exec("ALTER TABLE messages ADD COLUMN fresh_session INTEGER NOT NULL DEFAULT 0 CHECK(fresh_session IN (0,1))");
    }
    db.exec("CREATE INDEX IF NOT EXISTS session_starts ON messages(thread) WHERE fresh_session=1; PRAGMA user_version=35");
  })();
  if (version < 36) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('messages') WHERE name='image_group'").get()) {
      db.exec("ALTER TABLE messages ADD COLUMN image_group TEXT");
    }
    db.exec(`CREATE UNIQUE INDEX IF NOT EXISTS message_images ON messages(image_group);
      CREATE TABLE IF NOT EXISTS chat_images(
        image_group TEXT NOT NULL REFERENCES messages(image_group) ON DELETE CASCADE,
        ordinal INTEGER NOT NULL, jpeg BLOB NOT NULL, PRIMARY KEY(image_group,ordinal)
      ); PRAGMA user_version=36`);
  })();
  if (version < 37) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS chat_attempts(
    thread TEXT PRIMARY KEY NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
    attempt TEXT UNIQUE NOT NULL,
    status TEXT NOT NULL CHECK(status IN ('running','cancelled','interrupted','failed')),
    retryable INTEGER NOT NULL CHECK(retryable IN (0,1))
  ); PRAGMA user_version=37`))();
  if (version < 38) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('tasks') WHERE name='origin'").get()) {
      db.exec("ALTER TABLE tasks ADD COLUMN origin TEXT NOT NULL DEFAULT 'automatic' CHECK(origin IN ('automatic','manual'))");
    }
    db.exec("PRAGMA user_version=38");
  })();
  if (version < 39) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('messages') WHERE name='steer'").get()) {
      db.exec("ALTER TABLE messages ADD COLUMN steer INTEGER NOT NULL DEFAULT 0 CHECK(steer IN (0,1))");
    }
    db.exec("PRAGMA user_version=39");
  })();
  if (version < 40) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('threads') WHERE name='settled'").get()) {
      db.exec(`ALTER TABLE threads ADD COLUMN settled INTEGER NOT NULL DEFAULT 0 CHECK(settled IN (0,1));
        ALTER TABLE threads ADD COLUMN restored INTEGER NOT NULL DEFAULT 0`);
    }
    db.exec("PRAGMA user_version=40");
  })();
  if (version < 41) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('messages') WHERE name='compaction'").get()) {
      db.exec("ALTER TABLE messages ADD COLUMN compaction TEXT CHECK(compaction IS NULL OR role='assistant')");
    }
    db.exec(`CREATE INDEX IF NOT EXISTS session_boundaries ON messages(thread) WHERE fresh_session=1 OR compaction IS NOT NULL;
      PRAGMA user_version=41`);
  })();
  if (version < 42) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS summary_efforts(
    document TEXT NOT NULL PRIMARY KEY REFERENCES summary_generations(document),
    thinking TEXT NOT NULL CHECK(thinking IN ('off','minimal','low','medium','high','xhigh','max'))
  ); PRAGMA user_version=42`))();
  if (version < 43) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS agent_models(
    agent TEXT NOT NULL PRIMARY KEY REFERENCES agents(id) ON DELETE CASCADE,
    provider TEXT NOT NULL CHECK(provider<>''), model TEXT NOT NULL CHECK(model<>''),
    thinking TEXT CHECK(thinking IN ('off','minimal','low','medium','high','xhigh','max'))
  );
  CREATE TABLE IF NOT EXISTS task_models(
    task TEXT NOT NULL PRIMARY KEY REFERENCES tasks(id) ON DELETE CASCADE,
    provider TEXT NOT NULL, model TEXT NOT NULL, thinking TEXT
  ); PRAGMA user_version=43`))();
  if (version < 44) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('messages') WHERE name='unread_reply'").get()) {
      db.exec("ALTER TABLE messages ADD COLUMN unread_reply TEXT CHECK(unread_reply IS NULL OR role='assistant')");
    }
    db.exec(`CREATE UNIQUE INDEX IF NOT EXISTS unread_replies ON messages(thread) WHERE unread_reply IS NOT NULL;
      PRAGMA user_version=44`);
  })();
  if (version < 45) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('documents') WHERE name='change_token'").get()) {
      db.exec("ALTER TABLE documents ADD COLUMN change_token TEXT");
    }
    db.exec(`CREATE TABLE IF NOT EXISTS summary_requests(
      document TEXT NOT NULL PRIMARY KEY REFERENCES summary_generations(document),
      provider TEXT NOT NULL, model TEXT NOT NULL, thinking TEXT,
      images INTEGER NOT NULL CHECK(images BETWEEN 0 AND 8), described INTEGER NOT NULL CHECK(described>=0),
      failed INTEGER NOT NULL CHECK(failed>=0), timed_out INTEGER NOT NULL CHECK(timed_out>=0),
      CHECK(described+failed+timed_out<=images)
    ); PRAGMA user_version=45`);
  })();
  if (version < 46) db.transaction(()=>{
    db.exec(`CREATE TABLE IF NOT EXISTS agent_events(
      id TEXT PRIMARY KEY NOT NULL, agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
      kind TEXT NOT NULL, received INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS agent_timeline ON agent_events(agent,received DESC,id DESC);
    CREATE INDEX IF NOT EXISTS agent_event_expiry ON agent_events(received);
    PRAGMA user_version=46`);
  })();
  if (version < 47) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('tasks') WHERE name='runMode'").get()) {
      db.exec(`ALTER TABLE tasks ADD COLUMN runMode TEXT NOT NULL DEFAULT 'automatic' CHECK(runMode IN ('automatic','manual'));
        UPDATE tasks SET runMode=origin;
        UPDATE tasks SET origin='automatic' WHERE origin='manual' AND (id IN (SELECT id FROM agent_events)
          OR id IN (SELECT task FROM task_schedules) OR id IN (SELECT task FROM task_models));
        DELETE FROM task_models WHERE task IN (SELECT id FROM tasks WHERE runMode='manual')`);
    }
    if (!db.query("SELECT 1 FROM pragma_table_info('task_models') WHERE name='connection'").get()) {
      db.exec("ALTER TABLE task_models ADD COLUMN connection TEXT");
    }
    db.exec("PRAGMA user_version=47");
  })();
  if (version < 48) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS recording_deliveries(
    schedule TEXT NOT NULL REFERENCES schedules(id) ON DELETE CASCADE,
    recording TEXT NOT NULL REFERENCES recordings(id) ON DELETE CASCADE,
    trigger TEXT NOT NULL CHECK(trigger IN ('started','finished')), received INTEGER NOT NULL,
    provider TEXT NOT NULL, model TEXT NOT NULL, thinking TEXT,
    PRIMARY KEY(schedule,recording,trigger)
  );
  CREATE INDEX IF NOT EXISTS recording_delivery_queue ON recording_deliveries(received);
  PRAGMA user_version=48`))();
  if (version < 49) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('schedules') WHERE name='calendarRule'").get()) {
      db.exec("ALTER TABLE schedules ADD COLUMN calendarRule TEXT");
    }
    db.exec(`CREATE TABLE IF NOT EXISTS calendar_signals(
      task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
      schedule TEXT NOT NULL, occurrence TEXT NOT NULL, note TEXT NOT NULL,
      provider TEXT, retryAt INTEGER NOT NULL DEFAULT 0, UNIQUE(schedule,occurrence)
    ); PRAGMA user_version=49`);
  })();
  if (version < 50) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('calendar_signals') WHERE name='calendarPage'").get()) {
      db.exec("ALTER TABLE calendar_signals ADD COLUMN calendarPage TEXT");
    }
    db.exec("PRAGMA user_version=50");
  })();
  if (version < 51) migrateIntake(db);
  if (version < 52) migrateIntakeBindings(db);
  if (version < 53) migrateAgentModels(db);
  if (version < 54) migrateIntakeToolLog(db);
  if (version < 55) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('agents') WHERE name='smartRouting'").get()) {
      db.exec("ALTER TABLE agents ADD COLUMN smartRouting INTEGER NOT NULL DEFAULT 1 CHECK(smartRouting IN (0,1))");
    }
    for (const name of ["manualDefaultProvider","manualDefaultModel"]) {
      if (!db.query("SELECT 1 FROM pragma_table_info('task_models') WHERE name=?").get(name)) {
        db.exec(`ALTER TABLE task_models ADD COLUMN ${name} TEXT`);
      }
    }
    db.exec("PRAGMA user_version=55");
  })();
  if (version < 56) db.transaction(()=>{
    for (const name of ["avatar","color"]) {
      if (!db.query("SELECT 1 FROM pragma_table_info('agents') WHERE name=?").get(name)) {
        db.exec(`ALTER TABLE agents ADD COLUMN ${name} TEXT`);
      }
    }
    db.exec("PRAGMA user_version=56");
  })();
  if (version < 57) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('tasks') WHERE name='resolution'").get()) {
      db.exec("ALTER TABLE tasks ADD COLUMN resolution TEXT CHECK(resolution IN ('done','dismissed'))");
    }
    db.exec("PRAGMA user_version=57");
  })();
  if (version < 58) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('tasks') WHERE name='runNumber'").get()) {
      db.exec("ALTER TABLE tasks ADD COLUMN runNumber INTEGER NOT NULL DEFAULT 1");
    }
    if (!db.query("SELECT 1 FROM pragma_table_info('worker_dispatches') WHERE name='runId'").get()) {
      db.exec("ALTER TABLE worker_dispatches ADD COLUMN runId TEXT");
    }
    db.exec("PRAGMA user_version=58");
  })();
  if (version < 59) migrateDelegations(db);
  if (version < 60) migrateInboxItems(db);
  if (version < 61) migrateTaskInputs(db);
  if (version < 62) migrateWorkerInputs(db);
  if (version < 63) migrateRecordingSignals(db);
  if (version < 64) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('messages') WHERE name='agent_turn'").get()) {
      db.exec(`ALTER TABLE messages ADD COLUMN agent_turn TEXT
        CHECK(agent_turn IS NULL OR role='assistant' AND agent_turn IN ('greeting','notice'))`);
    }
    db.exec("PRAGMA user_version=64");
  })();
  if (version < 65) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS thread_requests(
    parent TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE, attempt TEXT NOT NULL, request TEXT NOT NULL,
    signature TEXT NOT NULL, destination TEXT REFERENCES threads(id) ON DELETE SET NULL,
    PRIMARY KEY(parent,attempt,request)
  ); PRAGMA user_version=65`))();
  if (version < 66) migrateThreadRuns(db);
  if (version < 67) migrateChatRestarts(db);
  if (version < 68) migrateThreadReceipts(db);
  if (version < 69) migrateDelegationTimeline(db);
  if (version < 70) migrateChatWork(db);
  if (version < 71) migrateSignalWaits(db);
  if (version < 72) migrateSignalTasks(db);
  if (version < 73) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('auto_record') WHERE name='provider'").get()) {
      db.exec(`ALTER TABLE auto_record ADD COLUMN provider TEXT NOT NULL DEFAULT 'mac' CHECK(provider IN ('mac','google'));
        UPDATE auto_record SET provider='google' WHERE length(event)=71 AND substr(event,1,7)='google:'
          AND substr(event,8) NOT GLOB '*[^0-9a-f]*'`);
    }
    db.exec("PRAGMA user_version=73");
  })();
  if (version < 74) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS summary_exports(
    document TEXT PRIMARY KEY NOT NULL REFERENCES document_versions(id) ON DELETE CASCADE,
    token TEXT NOT NULL, path TEXT NOT NULL, identity TEXT NOT NULL
  ); PRAGMA user_version=74`))();
  if (version < 75) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS ranking_samples(
    workspace TEXT PRIMARY KEY NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    generated INTEGER NOT NULL, meetings TEXT NOT NULL, queries INTEGER NOT NULL, fingerprint TEXT NOT NULL
  ); PRAGMA user_version=75`))();
  if (version < 76) migrateSearchIndex(db);
  if (version < 77) migrateSearchPostings(db);
  if (version < 78) migrateSearchRevisions(db);
  if (version < 79) migrateImageJobs(db);
  if (version < 80) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS memory_access(
    workspace TEXT PRIMARY KEY NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    sharing INTEGER NOT NULL, review INTEGER NOT NULL
  ); PRAGMA user_version=80`))();
  if (version < 81) migrateSummaryDocuments(db);
  if (version < 82) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS chat_plugins(
    id TEXT PRIMARY KEY NOT NULL, name TEXT UNIQUE NOT NULL, source TEXT UNIQUE NOT NULL,
    version TEXT NOT NULL, enabled INTEGER NOT NULL CHECK(enabled IN (0,1))
  ); CREATE TABLE IF NOT EXISTS chat_plugin_entries(
    id TEXT PRIMARY KEY NOT NULL, plugin TEXT NOT NULL REFERENCES chat_plugins(id) ON DELETE CASCADE,
    kind TEXT NOT NULL CHECK(kind IN ('skill','prompt')), name TEXT NOT NULL, description TEXT NOT NULL, body TEXT NOT NULL,
    UNIQUE(plugin,kind,name)
  ); PRAGMA user_version=82`))();
  if (version < 83) db.transaction(() => {
    if (!db.query("SELECT 1 FROM pragma_table_info('calendar_links') WHERE name='attendees'").get()) {
      db.exec("ALTER TABLE calendar_links ADD COLUMN attendees TEXT CHECK(attendees IS NULL OR json_type(attendees)='array')");
    }
    db.exec(`CREATE TRIGGER IF NOT EXISTS revision_calendar_attendees AFTER UPDATE OF attendees ON calendar_links
      BEGIN UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1; END;
      PRAGMA user_version=83`);
  })();
  if (version < 84) db.transaction(() => db.exec(`CREATE TABLE IF NOT EXISTS project_pins(
    project TEXT PRIMARY KEY NOT NULL REFERENCES projects(id) ON DELETE CASCADE
  );
  CREATE TABLE IF NOT EXISTS project_appearances(
    project TEXT PRIMARY KEY NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
    icon TEXT NOT NULL, color TEXT NOT NULL
  ); PRAGMA user_version=84`))();
  if (version < 85) db.transaction(() => db.exec(`CREATE TABLE IF NOT EXISTS agent_greetings(
    agent TEXT PRIMARY KEY NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
    thread TEXT NOT NULL UNIQUE REFERENCES threads(id) ON DELETE CASCADE,
    revision INTEGER NOT NULL, provider TEXT NOT NULL, model TEXT NOT NULL, connection TEXT NOT NULL
  ); PRAGMA user_version=85`))();
  if (version < 86) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('threads') WHERE name='agent_title'").get()) db.exec(`
      ALTER TABLE threads ADD COLUMN agent_title INTEGER NOT NULL DEFAULT 0;
      UPDATE threads SET agent_title=1 WHERE private_dialogue=1 AND archived=0 AND settled=0
        AND title=(SELECT name FROM agents WHERE id=threads.agent)
        AND (EXISTS(SELECT 1 FROM agent_greetings WHERE thread=threads.id) OR
          (SELECT agent_turn FROM messages WHERE thread=threads.id ORDER BY rowid LIMIT 1) IS NOT NULL)`);
    db.exec("PRAGMA user_version=86");
  })();
  if (version < 87) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('agents') WHERE name='workerApproval'").get()) db.exec(`
      ALTER TABLE agents ADD COLUMN workerApproval TEXT NOT NULL DEFAULT 'autoReview'
        CHECK(workerApproval IN ('ask','autoReview','fullAccess'));
      UPDATE agents SET workerApproval='ask'`);
    db.exec("PRAGMA user_version=87");
  })();
  if (version < 89) db.transaction(()=>{
    // Keep reservations after deletion because local skills stay on disk.
    db.exec("CREATE TABLE IF NOT EXISTS agent_skill_folders(agent TEXT PRIMARY KEY NOT NULL, name TEXT NOT NULL COLLATE NOCASE)");
    const entries=db.query<{agent:string;name:string},[]>(`SELECT agent,name FROM agent_skill_folders ORDER BY rowid`).all();
    entries.push(...db.query<{agent:string;name:string},[]>(`SELECT id AS agent,name FROM agents
      WHERE id NOT IN (SELECT agent FROM agent_skill_folders) ORDER BY rowid`).all());
    db.exec("DELETE FROM agent_skill_folders");
    bindSkillFolders(db,entries);
    db.exec("PRAGMA user_version=89");
  })();
  if (version < 90) db.transaction(() => {
    if (!db.query("SELECT 1 FROM pragma_table_info('meetings') WHERE name='project_id'").get()) {
      db.exec("ALTER TABLE meetings ADD COLUMN project_id TEXT REFERENCES projects(id) ON DELETE SET NULL");
    }
    if (db.query("SELECT 1 FROM sqlite_schema WHERE type='table' AND name='meeting_projects'").get()) {
      if (db.query("SELECT meeting FROM meeting_projects GROUP BY meeting HAVING count(*)>1 LIMIT 1").get()) {
        throw new Error("複数のプロジェクトに所属する会議があります。移行前に所属先を1つにしてください。");
      }
      // Backfilling an assignment is not a user edit.
      db.exec(`DROP TRIGGER IF EXISTS recent_meetings_meetings_update;
        UPDATE meetings SET project_id=(SELECT project FROM meeting_projects WHERE meeting=meetings.id)
          WHERE id IN (SELECT meeting FROM meeting_projects);
        DROP TABLE meeting_projects;`);
      installRecentTriggers(db);
    }
    db.exec(`CREATE INDEX IF NOT EXISTS meetings_project ON meetings(project_id,workspace);
      CREATE TRIGGER IF NOT EXISTS revision_meeting_project AFTER UPDATE OF project_id ON meetings
        BEGIN UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1; END;
      CREATE TRIGGER IF NOT EXISTS recent_project_INSERT AFTER INSERT ON meetings
        WHEN new.project_id IS NOT NULL BEGIN
          INSERT INTO recent_projects(id) VALUES(new.project_id) ON CONFLICT(id) DO UPDATE SET position=excluded.position;
        END;
      CREATE TRIGGER IF NOT EXISTS recent_project_UPDATE AFTER UPDATE OF project_id ON meetings
        WHEN old.project_id IS NOT new.project_id BEGIN
          INSERT INTO recent_projects(id) SELECT id FROM projects WHERE id=old.project_id
            ON CONFLICT(id) DO UPDATE SET position=excluded.position;
          INSERT INTO recent_projects(id) SELECT id FROM projects WHERE id=new.project_id
            ON CONFLICT(id) DO UPDATE SET position=excluded.position;
        END;
      PRAGMA user_version=90`);
  })();
  if (version < 91) migrateModelChoices(db);
  if (version < 92) db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('agents') WHERE name='dreamTime'").get()) {
      // Never send old conversations to a different destination after dropping the global switch.
      db.exec(`ALTER TABLE agents ADD COLUMN dreamTime TEXT NOT NULL DEFAULT '04:00';
        UPDATE agents SET dreaming=0 WHERE dreaming=1 AND NOT EXISTS (
          SELECT 1 FROM preferences p JOIN agent_models m ON m.agent=agents.id AND m.kind='unattended'
          WHERE p.workspace=agents.workspace AND json_valid(p.value)
          AND coalesce(json_extract(p.value,'$.memoryReview'),1)=1 AND coalesce(json_extract(p.value,'$.agentMemory'),1)=1
          AND json_extract(p.value,'$.dreamProvider')=m.provider AND json_extract(p.value,'$.dreamModel')=m.model
        );
        UPDATE messages SET pending_memory=0 WHERE pending_memory=1 AND thread IN (
          SELECT t.id FROM threads t JOIN agents a ON a.id=t.agent WHERE a.dreaming=0
        );
        UPDATE preferences SET value=json_remove(value,'$.agentMemory','$.memoryReview','$.dreamModel','$.dreamProvider','$.dreamThinking')
          WHERE json_valid(value);`);
    }
    db.exec("PRAGMA user_version=92");
  })();
  if (version < 93) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS draft_models(
    workspace TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    address TEXT NOT NULL, provider TEXT NOT NULL, model TEXT NOT NULL, thinking TEXT,
    PRIMARY KEY(workspace,address)
  ); PRAGMA user_version=93`))();
  if (version < 94) db.transaction(()=>db.exec(`CREATE TABLE IF NOT EXISTS recent_chat_models(
    workspace TEXT PRIMARY KEY NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
    provider TEXT NOT NULL, model TEXT NOT NULL, thinking TEXT
  ); PRAGMA user_version=94`))();
}

function migrateAutomation(db: Database, version: number) {
  db.transaction(() => {
    if (version < 23) db.exec(`
    CREATE TABLE IF NOT EXISTS transcription_attempts(
      recording TEXT PRIMARY KEY NOT NULL REFERENCES recordings(id), attempt TEXT NOT NULL UNIQUE,
      status TEXT NOT NULL CHECK(status IN ('running','cancelled','failed','stalled','interrupted')),
      locale TEXT NOT NULL, stall_minutes INTEGER NOT NULL CHECK(stall_minutes BETWEEN 1 AND 3),
      dismissed INTEGER NOT NULL DEFAULT 0, language_detection TEXT NOT NULL DEFAULT '"off"'
    );
    `);
    else if (version === 23) db.exec(`ALTER TABLE transcription_attempts ADD COLUMN language_detection TEXT NOT NULL DEFAULT '"off"'`);
    if (!db.query("SELECT 1 FROM pragma_table_info('tasks') WHERE name='notice'").get()) db.exec(`
      ALTER TABLE tasks ADD COLUMN notice TEXT NOT NULL DEFAULT 'report' CHECK(notice IN ('report','question','suggestion','dismissed'));
      ALTER TABLE tasks ADD COLUMN revision INTEGER NOT NULL DEFAULT 0;
      CREATE INDEX tasks_by_thread ON tasks(thread) WHERE thread IS NOT NULL;
      ALTER TABLE messages ADD COLUMN task TEXT REFERENCES tasks(id) ON DELETE SET NULL;
      CREATE INDEX task_messages ON messages(task) WHERE task IS NOT NULL;
      UPDATE messages SET task=(SELECT id FROM tasks WHERE tasks.thread=messages.thread)
        WHERE rowid IN (SELECT m.rowid FROM tasks t JOIN messages m ON m.thread=t.thread
          WHERE m.rowid IN (SELECT rowid FROM messages WHERE thread=t.thread ORDER BY rowid LIMIT 2));
    `);
    db.exec(`CREATE TABLE IF NOT EXISTS task_events(
      task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
      schedule TEXT NOT NULL, event TEXT NOT NULL, start INTEGER NOT NULL, series TEXT NOT NULL,
      UNIQUE(schedule,event,start)
    );
    CREATE INDEX IF NOT EXISTS series_history ON calendar_links(series,start DESC) WHERE series<>'';
    CREATE TABLE IF NOT EXISTS task_reviews(
      task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
      schedule TEXT NOT NULL, until INTEGER NOT NULL
    );
    DROP VIEW IF EXISTS waiting_transcripts;
    CREATE VIEW waiting_transcripts AS SELECT e.task FROM task_recordings e
      WHERE e.trigger='finished' AND NOT EXISTS (SELECT 1 FROM transcripts t JOIN transcript_segments s
        ON s.revision=t.current_revision WHERE t.recording=e.recording AND trim(s.text)<>''
        AND NOT EXISTS (SELECT 1 FROM live_revisions l WHERE l.revision=t.current_revision));
    PRAGMA user_version=26`);
    migrateTaskSchedules(db);
  })();
}

function migrateTaskSchedules(db: Database) {
  db.exec(`CREATE TABLE IF NOT EXISTS task_schedules(
    task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
    schedule TEXT REFERENCES schedules(id) ON DELETE SET NULL
  );
  CREATE INDEX IF NOT EXISTS scheduled_tasks ON task_schedules(schedule);
  INSERT OR IGNORE INTO task_schedules(task,schedule)
    SELECT source.task,s.id FROM (
      SELECT task,schedule,trigger FROM task_recordings UNION ALL
      SELECT task,schedule,'preparation' FROM task_events UNION ALL
      SELECT task,schedule,'weeklyReview' FROM task_reviews
    ) source JOIN tasks t ON t.id=source.task
    LEFT JOIN schedules s ON s.id=source.schedule AND s.agent=t.agent AND s.trigger=source.trigger AND s.prompt=t.prompt
    WHERE t.thread IS NULL;
  CREATE VIEW IF NOT EXISTS held_tasks AS
    SELECT t.id AS task,CASE WHEN s.id IS NULL THEN 'revoked' ELSE 'paused' END AS reason
    FROM task_schedules link JOIN tasks t ON t.id=link.task
    LEFT JOIN schedules s ON s.id=link.schedule AND s.agent=t.agent
    WHERE t.thread IS NULL AND (s.id IS NULL OR s.enabled=0);
  UPDATE tasks SET status='cancelled',error='' WHERE status IN ('pending','running')
    AND id IN (SELECT task FROM held_tasks WHERE reason='revoked');
  PRAGMA user_version=27`);
}

function migratePreferencesAndTasks(db: Database, root: string, version: number) {
  if (version < 6) migrateLibrary(db,root,version);
  db.transaction(()=>{
    if (!db.query("SELECT 1 FROM pragma_table_info('recordings') WHERE name='source'").get()) {
      db.exec("ALTER TABLE recordings ADD COLUMN source TEXT NOT NULL DEFAULT 'both' CHECK(source IN ('both','mic','system'))");
    }
    if (!db.query("SELECT 1 FROM pragma_table_info('agents') WHERE name='skills'").get()) {
      db.exec("ALTER TABLE agents ADD COLUMN skills TEXT NOT NULL DEFAULT '[]'");
    }
    if (!db.query("SELECT 1 FROM pragma_table_info('agents') WHERE name='dreaming'").get()) db.exec(`
      ALTER TABLE agents ADD COLUMN dreaming INTEGER NOT NULL DEFAULT 0;
      ALTER TABLE agents ADD COLUMN reviewed INTEGER NOT NULL DEFAULT 0;
      ALTER TABLE threads ADD COLUMN private_dialogue INTEGER NOT NULL DEFAULT 0;
      ALTER TABLE messages ADD COLUMN pending_memory INTEGER NOT NULL DEFAULT 0;
      CREATE INDEX memory_queue ON messages(created,thread) WHERE pending_memory=1;
    `);
    db.exec(`CREATE TABLE IF NOT EXISTS schedules(
      id TEXT PRIMARY KEY NOT NULL, agent TEXT NOT NULL REFERENCES agents(id), trigger TEXT NOT NULL,
      minutes INTEGER NOT NULL, prompt TEXT NOT NULL, due INTEGER, enabled INTEGER NOT NULL DEFAULT 1
    );
    CREATE TABLE IF NOT EXISTS tasks(
      id TEXT PRIMARY KEY NOT NULL, agent TEXT NOT NULL REFERENCES agents(id), prompt TEXT NOT NULL,
      meeting TEXT REFERENCES meetings(id), thread TEXT REFERENCES threads(id), created INTEGER NOT NULL,
      status TEXT NOT NULL DEFAULT 'pending', seen INTEGER NOT NULL DEFAULT 0, error TEXT NOT NULL DEFAULT ''
    );
    CREATE INDEX IF NOT EXISTS agent_inbox ON tasks(agent,created DESC);
    CREATE INDEX IF NOT EXISTS task_queue ON tasks(status,created);
    CREATE TABLE IF NOT EXISTS task_recordings(
      task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id), schedule TEXT NOT NULL,
      recording TEXT NOT NULL REFERENCES recordings(id), trigger TEXT NOT NULL CHECK(trigger IN ('started','finished')),
      UNIQUE(schedule,recording,trigger)
    );
    UPDATE tasks SET status='cancelled',error='対象録音が不明です。' WHERE meeting IS NOT NULL AND status='pending'
      AND id NOT IN (SELECT task FROM task_recordings);
    CREATE TABLE IF NOT EXISTS auto_record(event TEXT NOT NULL, start INTEGER NOT NULL, PRIMARY KEY(event,start));
    CREATE TABLE IF NOT EXISTS audio_retention(
      recording TEXT PRIMARY KEY NOT NULL REFERENCES recordings(id), completed INTEGER NOT NULL,
      identity TEXT NOT NULL, pending INTEGER NOT NULL DEFAULT 0
    );
    CREATE TABLE IF NOT EXISTS shot_edits(
      shot TEXT PRIMARY KEY NOT NULL REFERENCES screenshots(id), version INTEGER NOT NULL,
      crop TEXT, jpeg BLOB, recognized_text TEXT NOT NULL, CHECK((crop IS NULL)=(jpeg IS NULL))
    );
    CREATE TABLE IF NOT EXISTS summary_generations(
      document TEXT PRIMARY KEY NOT NULL REFERENCES document_versions(id), provider TEXT NOT NULL,
      model TEXT NOT NULL, detail TEXT NOT NULL, language TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS summary_sources(
      document TEXT NOT NULL REFERENCES summary_generations(document), revision TEXT NOT NULL REFERENCES transcript_revisions(id),
      PRIMARY KEY(document,revision)
    );
    CREATE TABLE IF NOT EXISTS live_utterances(
      recording TEXT NOT NULL REFERENCES recordings(id), source TEXT NOT NULL CHECK(source IN ('mic','system')),
      start_ms INTEGER NOT NULL, end_ms INTEGER NOT NULL, text TEXT NOT NULL
    );
    CREATE INDEX IF NOT EXISTS live_by_recording ON live_utterances(recording);
    CREATE TABLE IF NOT EXISTS live_revisions(revision TEXT PRIMARY KEY NOT NULL REFERENCES transcript_revisions(id));
    CREATE TABLE IF NOT EXISTS meeting_notes(meeting TEXT PRIMARY KEY NOT NULL REFERENCES meetings(id),checkpoint TEXT NOT NULL);
    CREATE TABLE IF NOT EXISTS memory_checkpoints(agent TEXT PRIMARY KEY NOT NULL REFERENCES agents(id),cutoff INTEGER NOT NULL);
    CREATE INDEX IF NOT EXISTS agent_dialogue ON threads(agent,updated DESC) WHERE archived=0 AND private_dialogue=1;
    CREATE TABLE IF NOT EXISTS skill_versions(
      workspace TEXT NOT NULL, name TEXT NOT NULL, revision INTEGER NOT NULL, description TEXT NOT NULL,
      instructions TEXT NOT NULL, archived INTEGER NOT NULL, created INTEGER NOT NULL,
      PRIMARY KEY(workspace,name,revision)
    );
    CREATE TABLE IF NOT EXISTS skill_usage(workspace TEXT NOT NULL,name TEXT NOT NULL,uses INTEGER NOT NULL,
      PRIMARY KEY(workspace,name));
    UPDATE agents SET memory='# MEMORY.md' || substr(memory,9) WHERE substr(memory,1,9)='# MEMORY' || char(10);
    CREATE TABLE IF NOT EXISTS agent_projections(agent TEXT NOT NULL REFERENCES agents(id), file TEXT NOT NULL,
      digest TEXT NOT NULL, PRIMARY KEY(agent,file));
    CREATE TABLE IF NOT EXISTS skill_state(workspace TEXT NOT NULL,name TEXT NOT NULL,
      pinned INTEGER NOT NULL DEFAULT 0,locked INTEGER NOT NULL DEFAULT 0,
      activity INTEGER NOT NULL,PRIMARY KEY(workspace,name));
    PRAGMA user_version=22`);
    installRecents(db);
  })();
}

function installRecents(db:Database) {
  for (const table of ["meetings","projects"]) {
    db.exec(`CREATE TABLE IF NOT EXISTS recent_${table}(
      position INTEGER PRIMARY KEY, id TEXT UNIQUE NOT NULL REFERENCES ${table}(id) ON DELETE CASCADE
    );
    INSERT OR IGNORE INTO recent_${table}(id) SELECT id FROM ${table} ORDER BY ${table === "meetings" ? "created," : ""}rowid;`);
  }
  installRecentTriggers(db);
}

function installRecentTriggers(db:Database) {
  for (const [source,target,key] of [
    ["meetings","meetings","new.id"], ["projects","projects","new.id"],
    ["meeting_info","meetings","new.meeting"], ["documents","meetings","new.meeting"],
    ["recordings","meetings","new.meeting"], ["screenshots","meetings","new.meeting"],
    ["transcripts","meetings","(SELECT meeting FROM recordings WHERE id=new.recording)"],
  ]) {
    for (const action of ["insert","update"]) {
      db.exec(`CREATE TRIGGER IF NOT EXISTS recent_${source}_${target}_${action} AFTER ${action} ON ${source}
        BEGIN INSERT INTO recent_${target}(id) SELECT id FROM ${target} WHERE id=${key}
          ON CONFLICT(id) DO UPDATE SET position=excluded.position; END`);
    }
  }
}

function migrateLibrary(db:Database,root:string,version:number) {
  if (version === 5) return;
  if (version === 4) return migrateThreads(db);
  migrateRecordings(db, root, version);
  db.transaction(() => db.exec(`
    CREATE TABLE IF NOT EXISTS projects(
      id TEXT PRIMARY KEY NOT NULL, workspace TEXT NOT NULL REFERENCES workspaces(id),
      name TEXT NOT NULL COLLATE NOCASE, instructions TEXT NOT NULL, UNIQUE(workspace,name)
    );
    CREATE TABLE IF NOT EXISTS meeting_info(
      meeting TEXT PRIMARY KEY NOT NULL REFERENCES meetings(id), favorite INTEGER NOT NULL DEFAULT 0,
      trashed INTEGER NOT NULL DEFAULT 0, participants TEXT NOT NULL DEFAULT ''
    );
    CREATE TABLE IF NOT EXISTS calendar_links(
      meeting TEXT PRIMARY KEY NOT NULL REFERENCES meetings(id), event TEXT NOT NULL, series TEXT NOT NULL,
      start INTEGER NOT NULL, end INTEGER NOT NULL, url TEXT NOT NULL, title TEXT NOT NULL, participants TEXT NOT NULL,
      UNIQUE(event,start)
    );
    CREATE TABLE IF NOT EXISTS document_versions(
      id TEXT PRIMARY KEY NOT NULL, meeting TEXT NOT NULL REFERENCES meetings(id), kind TEXT NOT NULL CHECK(kind IN ('summary','canvas')),
      body TEXT NOT NULL, created INTEGER NOT NULL, origin TEXT NOT NULL, UNIQUE(meeting,kind,id)
    );
    CREATE TABLE IF NOT EXISTS documents(
      meeting TEXT NOT NULL, kind TEXT NOT NULL, current TEXT NOT NULL, PRIMARY KEY(meeting,kind),
      FOREIGN KEY(meeting,kind,current) REFERENCES document_versions(meeting,kind,id)
    );
    CREATE TABLE IF NOT EXISTS shot_info(
      shot TEXT PRIMARY KEY NOT NULL REFERENCES screenshots(id), caption TEXT NOT NULL, hidden INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS meetings_date ON meetings(workspace,created DESC);
    CREATE TABLE IF NOT EXISTS preferences(
      workspace TEXT PRIMARY KEY REFERENCES workspaces(id), value TEXT NOT NULL
    );
    CREATE TABLE IF NOT EXISTS threads(
      id TEXT PRIMARY KEY, meeting TEXT NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
      title TEXT NOT NULL, archived INTEGER NOT NULL DEFAULT 0, updated INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS meeting_threads ON threads(meeting,updated DESC);
    CREATE TABLE IF NOT EXISTS messages(
      thread TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
      role TEXT NOT NULL CHECK(role IN ('user','assistant')), body TEXT NOT NULL, created INTEGER NOT NULL
    );
    CREATE INDEX IF NOT EXISTS thread_messages ON messages(thread);
    PRAGMA user_version = 4;
  `))();
  migrateThreads(db);
}

function migrateThreads(db:Database) {
  db.transaction(()=>{
    db.exec(`CREATE TABLE IF NOT EXISTS agents(
      id TEXT PRIMARY KEY NOT NULL, workspace TEXT NOT NULL REFERENCES workspaces(id),
      name TEXT NOT NULL COLLATE NOCASE, soul TEXT NOT NULL, memory TEXT NOT NULL, remember INTEGER NOT NULL,
      paused INTEGER NOT NULL, language TEXT NOT NULL, revision INTEGER NOT NULL, UNIQUE(workspace,name)
    )`);
    if (!db.query("SELECT 1 FROM pragma_table_info('threads') WHERE name='workspace'").get()) db.exec(`
      ALTER TABLE messages RENAME TO legacy_messages;
      ALTER TABLE threads RENAME TO legacy_threads;
      CREATE TABLE threads(
        id TEXT PRIMARY KEY NOT NULL, workspace TEXT NOT NULL REFERENCES workspaces(id),
        meeting TEXT REFERENCES meetings(id) ON DELETE CASCADE, agent TEXT REFERENCES agents(id),
        title TEXT NOT NULL, archived INTEGER NOT NULL DEFAULT 0, updated INTEGER NOT NULL,
        CHECK (meeting IS NULL OR agent IS NULL)
      );
      INSERT INTO threads SELECT t.id,m.workspace,t.meeting,NULL,t.title,t.archived,t.updated
        FROM legacy_threads t JOIN meetings m ON m.id=t.meeting;
      CREATE TABLE messages(
        thread TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
        role TEXT NOT NULL CHECK(role IN ('user','assistant')), body TEXT NOT NULL, created INTEGER NOT NULL
      );
      INSERT INTO messages SELECT * FROM legacy_messages ORDER BY rowid;
      DROP TABLE legacy_messages;
      DROP TABLE legacy_threads;
      CREATE INDEX thread_messages ON messages(thread);
      CREATE INDEX conversation_scope ON threads(workspace,meeting,agent,updated DESC);
    `);
    db.exec("PRAGMA user_version=5");
  })();
}

function migrateRecordings(db: Database, root: string, version: number) {
  if (version === 3) return;
  if (version === 2) {
    db.transaction(() => {
      db.exec("ALTER TABLE meetings ADD COLUMN note TEXT NOT NULL DEFAULT ''; PRAGMA user_version = 3;");
    })();
    return;
  }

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
