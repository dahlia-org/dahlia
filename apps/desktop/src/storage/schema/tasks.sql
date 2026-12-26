CREATE TABLE schedules (
  id TEXT PRIMARY KEY NOT NULL,
  agent TEXT NOT NULL REFERENCES agents(id),
  trigger TEXT NOT NULL,
  minutes INTEGER NOT NULL,
  prompt TEXT NOT NULL,
  due INTEGER,
  enabled INTEGER NOT NULL DEFAULT 1,
  name TEXT NOT NULL DEFAULT '',
  calendarRule TEXT
) STRICT;

CREATE TABLE schedule_clocks (
  schedule TEXT PRIMARY KEY NOT NULL REFERENCES schedules(id) ON DELETE CASCADE,
  zone TEXT NOT NULL,
  anchor INTEGER NOT NULL,
  lastDay INTEGER
) STRICT;

CREATE TABLE tasks (
  id TEXT PRIMARY KEY NOT NULL,
  agent TEXT NOT NULL REFERENCES agents(id),
  prompt TEXT NOT NULL,
  meeting TEXT REFERENCES meetings(id),
  thread TEXT REFERENCES threads(id),
  created INTEGER NOT NULL,
  status TEXT NOT NULL DEFAULT 'pending',
  seen INTEGER NOT NULL DEFAULT 0,
  error TEXT NOT NULL DEFAULT '',
  notice TEXT NOT NULL DEFAULT 'report' CHECK(notice IN ('report','question','suggestion','dismissed')),
  revision INTEGER NOT NULL DEFAULT 0,
  placement TEXT NOT NULL DEFAULT 'active' CHECK(placement IN ('active','settled','continued','settling')),
  searchGrant TEXT,
  origin TEXT NOT NULL DEFAULT 'automatic' CHECK(origin IN ('automatic','manual')),
  runMode TEXT NOT NULL DEFAULT 'automatic' CHECK(runMode IN ('automatic','manual')),
  resolution TEXT CHECK(resolution IN ('done','dismissed')),
  runNumber INTEGER NOT NULL DEFAULT 1,
  runToken TEXT
) STRICT;
CREATE INDEX agent_inbox ON tasks(agent,created DESC);
CREATE INDEX task_queue ON tasks(status,created);
CREATE INDEX tasks_by_thread ON tasks(thread) WHERE thread IS NOT NULL;

CREATE TABLE task_events (
  task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  schedule TEXT NOT NULL,
  event TEXT NOT NULL,
  start INTEGER NOT NULL,
  series TEXT NOT NULL,
  UNIQUE(schedule,event,start)
) STRICT;

CREATE TABLE task_reviews (
  task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  schedule TEXT NOT NULL,
  until INTEGER NOT NULL
) STRICT;

CREATE TABLE task_schedules (
  task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  schedule TEXT REFERENCES schedules(id) ON DELETE SET NULL
) STRICT;
CREATE INDEX scheduled_tasks ON task_schedules(schedule);

CREATE TABLE task_recordings (
  task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id),
  schedule TEXT NOT NULL,
  recording TEXT NOT NULL REFERENCES recordings(id),
  trigger TEXT NOT NULL CHECK(trigger IN ('started','finished')),
  UNIQUE(schedule,recording,trigger)
) STRICT;

CREATE TABLE task_models (
  task TEXT NOT NULL PRIMARY KEY REFERENCES tasks(id) ON DELETE CASCADE,
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  thinking TEXT,
  connection TEXT,
  manualDefaultProvider TEXT,
  manualDefaultModel TEXT
) STRICT;

CREATE TABLE worker_dispatches (
  origin TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  request TEXT NOT NULL,
  signature TEXT NOT NULL,
  task TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  runId TEXT,
  steerState TEXT CHECK(steerState IN ('sending','reopening','consumed')),
  steerText TEXT,
  PRIMARY KEY(origin,request)
) STRICT;
CREATE INDEX dispatched_tasks ON worker_dispatches(task);

CREATE TABLE worker_queue (
  runId TEXT PRIMARY KEY NOT NULL,
  task TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  prompt TEXT NOT NULL,
  created INTEGER NOT NULL,
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  connection TEXT NOT NULL,
  events TEXT CHECK(events IS NULL OR json_valid(events))
) STRICT;
CREATE INDEX worker_queue_task ON worker_queue(task);

CREATE TABLE agent_events (
  id TEXT PRIMARY KEY NOT NULL,
  agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  received INTEGER NOT NULL
) STRICT;
CREATE INDEX agent_timeline ON agent_events(agent,received DESC,id DESC);
CREATE INDEX agent_event_expiry ON agent_events(received);

CREATE TABLE recording_deliveries (
  schedule TEXT NOT NULL REFERENCES schedules(id) ON DELETE CASCADE,
  recording TEXT NOT NULL REFERENCES recordings(id) ON DELETE CASCADE,
  trigger TEXT NOT NULL CHECK(trigger IN ('started','finished')),
  received INTEGER NOT NULL,
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  thinking TEXT,
  PRIMARY KEY(schedule,recording,trigger)
) STRICT;
CREATE INDEX recording_delivery_queue ON recording_deliveries(received);

CREATE TABLE calendar_signals (
  task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  schedule TEXT NOT NULL,
  occurrence TEXT NOT NULL,
  note TEXT NOT NULL,
  provider TEXT,
  retryAt INTEGER NOT NULL DEFAULT 0,
  calendarPage TEXT,
  UNIQUE(schedule,occurrence)
) STRICT;

CREATE TABLE recording_signals (
  event TEXT PRIMARY KEY NOT NULL REFERENCES agent_events(id) ON DELETE CASCADE,
  schedule TEXT NOT NULL,
  recording TEXT NOT NULL REFERENCES recordings(id) ON DELETE CASCADE,
  trigger TEXT NOT NULL CHECK(trigger IN ('started','finished')),
  instructions TEXT NOT NULL,
  handled INTEGER,
  report TEXT REFERENCES agent_items(id) ON DELETE SET NULL,
  wait_until INTEGER,
  UNIQUE(schedule,recording,trigger)
) STRICT;
CREATE INDEX recording_signal_group ON recording_signals(recording,trigger,handled);

CREATE TABLE signal_tasks (
  event TEXT PRIMARY KEY NOT NULL REFERENCES agent_events(id) ON DELETE CASCADE,
  task TEXT NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  queued TEXT REFERENCES worker_queue(runId) ON DELETE CASCADE
) STRICT;
CREATE INDEX pending_signal_tasks ON signal_tasks(queued) WHERE queued IS NOT NULL;
CREATE INDEX signal_tasks_by_task ON signal_tasks(task);

CREATE TABLE agent_items (
  id TEXT PRIMARY KEY NOT NULL,
  agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
  task TEXT REFERENCES tasks(id) ON DELETE SET NULL,
  created INTEGER NOT NULL,
  updated INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('question','report','suggestion')),
  title TEXT NOT NULL,
  body TEXT NOT NULL,
  options TEXT NOT NULL,
  recommended INTEGER,
  status TEXT NOT NULL DEFAULT 'open' CHECK(status IN ('open','done','dismissed')),
  revision INTEGER NOT NULL DEFAULT 1,
  answer TEXT,
  responseEvent TEXT UNIQUE,
  handled INTEGER,
  attempt TEXT NOT NULL,
  signature TEXT NOT NULL,
  UNIQUE(agent,attempt,signature)
) STRICT;
CREATE INDEX agent_item_feed ON agent_items(agent,status,created DESC,id DESC);
CREATE INDEX global_item_feed ON agent_items(status,created DESC,id DESC);
CREATE INDEX pending_item_answers ON agent_items(agent,updated) WHERE responseEvent IS NOT NULL AND handled IS NULL;

CREATE TABLE task_event_inputs (
  task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  runNumber INTEGER NOT NULL,
  events TEXT NOT NULL CHECK(json_valid(events))
) STRICT;

CREATE TABLE intake_sources (
  id TEXT PRIMARY KEY NOT NULL,
  agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
  connection TEXT NOT NULL,
  rule TEXT NOT NULL,
  destination TEXT NOT NULL,
  revision INTEGER NOT NULL DEFAULT 1,
  enabled INTEGER NOT NULL CHECK(enabled IN (0,1)),
  due INTEGER NOT NULL,
  since INTEGER,
  packageKey TEXT,
  bindingState TEXT
    CHECK( (packageKey IS NULL AND bindingState IS NULL) OR (packageKey IS NOT NULL AND bindingState IS NOT NULL AND bindingState IN ('assigned','unbound','retired') AND (bindingState='assigned' OR enabled=0)) ),
  keepToolDetails INTEGER NOT NULL DEFAULT 0 CHECK(keepToolDetails IN (0,1))
) STRICT;
CREATE INDEX intake_due ON intake_sources(enabled,due);
CREATE INDEX intake_owner ON intake_sources(agent);
CREATE UNIQUE INDEX intake_binding ON intake_sources(agent,packageKey)
  WHERE bindingState IN ('assigned','unbound');

CREATE TABLE intake_runs (
  id TEXT PRIMARY KEY NOT NULL,
  source TEXT NOT NULL REFERENCES intake_sources(id) ON DELETE CASCADE,
  started INTEGER NOT NULL,
  since INTEGER NOT NULL,
  finished INTEGER,
  status TEXT NOT NULL,
  observed INTEGER NOT NULL DEFAULT 0,
  added INTEGER NOT NULL DEFAULT 0,
  prompt TEXT NOT NULL,
  response TEXT NOT NULL DEFAULT '',
  destination TEXT NOT NULL
) STRICT;
CREATE INDEX intake_history ON intake_runs(source,started DESC);
CREATE UNIQUE INDEX intake_active ON intake_runs((1)) WHERE finished IS NULL;

CREATE TABLE intake_items (
  source TEXT NOT NULL REFERENCES intake_sources(id) ON DELETE CASCADE,
  itemKey TEXT NOT NULL,
  task TEXT NOT NULL UNIQUE REFERENCES tasks(id) ON DELETE CASCADE,
  topic TEXT,
  reference TEXT,
  occurred INTEGER NOT NULL,
  url TEXT,
  PRIMARY KEY(source,itemKey)
) STRICT;
CREATE INDEX intake_topic ON intake_items(source,topic) WHERE topic IS NOT NULL;

CREATE TABLE intake_decisions (
  task TEXT PRIMARY KEY NOT NULL REFERENCES intake_items(task) ON DELETE CASCADE,
  handled INTEGER NOT NULL
) STRICT;

CREATE TABLE intake_tool_calls (
  run TEXT NOT NULL REFERENCES intake_runs(id) ON DELETE CASCADE,
  ordinal INTEGER NOT NULL,
  name TEXT NOT NULL,
  failed INTEGER NOT NULL,
  input TEXT,
  result TEXT,
  inputTruncated INTEGER NOT NULL,
  resultTruncated INTEGER NOT NULL,
  PRIMARY KEY(run,ordinal)
) STRICT;

CREATE VIEW waiting_transcripts AS SELECT e.task FROM task_recordings e
  WHERE e.trigger='finished' AND NOT EXISTS (SELECT 1 FROM transcripts t JOIN transcript_segments s
    ON s.revision=t.current_revision WHERE t.recording=e.recording AND trim(s.text)<>''
    AND NOT EXISTS (SELECT 1 FROM live_revisions l WHERE l.revision=t.current_revision));

CREATE VIEW held_tasks AS
  SELECT t.id AS task,CASE WHEN s.id IS NULL THEN 'revoked' ELSE 'paused' END AS reason
  FROM task_schedules link JOIN tasks t ON t.id=link.task
  LEFT JOIN schedules s ON s.id=link.schedule AND s.agent=t.agent
  WHERE t.thread IS NULL AND (s.id IS NULL OR s.enabled=0);

CREATE TRIGGER discard_task_inputs AFTER UPDATE OF status ON tasks
  WHEN NEW.status IN ('failed','cancelled','completed')
  BEGIN DELETE FROM task_event_inputs WHERE task=NEW.id; END;

CREATE TRIGGER preserve_later_worker_resolution AFTER UPDATE OF resolution ON tasks
  WHEN OLD.resolution IS NOT NEW.resolution
  BEGIN UPDATE worker_dispatches SET steerState='sending' WHERE task=NEW.id AND steerState='reopening'; END;

CREATE TRIGGER release_worker_input_text AFTER UPDATE OF status ON tasks
  WHEN NEW.status IN ('completed','failed','cancelled')
  BEGIN UPDATE worker_dispatches SET steerText=NULL WHERE task=NEW.id AND steerText IS NOT NULL; END;
