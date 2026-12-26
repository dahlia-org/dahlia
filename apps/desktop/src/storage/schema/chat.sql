CREATE TABLE agents (
  id TEXT PRIMARY KEY NOT NULL,
  workspace TEXT NOT NULL REFERENCES workspaces(id),
  name TEXT NOT NULL COLLATE NOCASE,
  soul TEXT NOT NULL,
  memory TEXT NOT NULL,
  remember INTEGER NOT NULL,
  paused INTEGER NOT NULL,
  language TEXT NOT NULL,
  revision INTEGER NOT NULL,
  skills TEXT NOT NULL DEFAULT '[]',
  dreaming INTEGER NOT NULL DEFAULT 0,
  reviewed INTEGER NOT NULL DEFAULT 0,
  workerDenied TEXT NOT NULL DEFAULT '[]',
  smartRouting INTEGER NOT NULL DEFAULT 1 CHECK(smartRouting IN (0,1)),
  avatar TEXT,
  color TEXT,
  workerApproval TEXT NOT NULL DEFAULT 'autoReview'
    CHECK(workerApproval IN ('ask','autoReview','fullAccess')),
  dreamTime TEXT NOT NULL DEFAULT '04:00',
  UNIQUE(workspace,name)
) STRICT;

CREATE TABLE agent_skill_folders (
  agent TEXT PRIMARY KEY NOT NULL,
  name TEXT NOT NULL COLLATE NOCASE
) STRICT;

CREATE TABLE "agent_models" (
  agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK(kind IN ('unattended','intake')),
  provider TEXT NOT NULL CHECK(provider<>''),
  model TEXT NOT NULL CHECK(model<>''),
  thinking TEXT CHECK(thinking IN ('off','minimal','low','medium','high','xhigh','max')),
  PRIMARY KEY(agent,kind)
) STRICT;

CREATE TABLE agent_packages (
  agent TEXT PRIMARY KEY NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
  definition TEXT NOT NULL,
  assets TEXT NOT NULL,
  instructions TEXT NOT NULL
) STRICT;

CREATE TABLE agent_projections (
  agent TEXT NOT NULL REFERENCES agents(id),
  file TEXT NOT NULL,
  digest TEXT NOT NULL,
  PRIMARY KEY(agent,file)
) STRICT;

CREATE TABLE agent_greetings (
  agent TEXT PRIMARY KEY NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
  thread TEXT NOT NULL UNIQUE REFERENCES threads(id) ON DELETE CASCADE,
  revision INTEGER NOT NULL,
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  connection TEXT NOT NULL
) STRICT;

CREATE TABLE agent_reminders (
  id TEXT PRIMARY KEY NOT NULL,
  agent TEXT NOT NULL REFERENCES agents(id) ON DELETE CASCADE,
  due INTEGER NOT NULL,
  note TEXT NOT NULL,
  UNIQUE(agent,due,note)
) STRICT;
CREATE INDEX agent_reminders_due ON agent_reminders(due);

CREATE TABLE memory_checkpoints (
  agent TEXT PRIMARY KEY NOT NULL REFERENCES agents(id),
  cutoff INTEGER NOT NULL
) STRICT;

CREATE TABLE memory_access (
  workspace TEXT PRIMARY KEY NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
  sharing INTEGER NOT NULL,
  review INTEGER NOT NULL
) STRICT;

CREATE TABLE skill_versions (
  workspace TEXT NOT NULL,
  name TEXT NOT NULL,
  revision INTEGER NOT NULL,
  description TEXT NOT NULL,
  instructions TEXT NOT NULL,
  archived INTEGER NOT NULL,
  created INTEGER NOT NULL,
  PRIMARY KEY(workspace,name,revision)
) STRICT;

CREATE TABLE skill_usage (
  workspace TEXT NOT NULL,
  name TEXT NOT NULL,
  uses INTEGER NOT NULL,
  PRIMARY KEY(workspace,name)
) STRICT;

CREATE TABLE skill_state (
  workspace TEXT NOT NULL,
  name TEXT NOT NULL,
  pinned INTEGER NOT NULL DEFAULT 0,
  locked INTEGER NOT NULL DEFAULT 0,
  activity INTEGER NOT NULL,
  PRIMARY KEY(workspace,name)
) STRICT;

CREATE TABLE threads (
  id TEXT PRIMARY KEY NOT NULL,
  workspace TEXT NOT NULL REFERENCES workspaces(id),
  meeting TEXT REFERENCES meetings(id) ON DELETE CASCADE,
  agent TEXT REFERENCES agents(id),
  title TEXT NOT NULL,
  archived INTEGER NOT NULL DEFAULT 0,
  updated INTEGER NOT NULL,
  private_dialogue INTEGER NOT NULL DEFAULT 0,
  settled INTEGER NOT NULL DEFAULT 0 CHECK(settled IN (0,1)),
  restored INTEGER NOT NULL DEFAULT 0,
  agent_title INTEGER NOT NULL DEFAULT 0,
  CHECK (meeting IS NULL OR agent IS NULL)
) STRICT;
CREATE INDEX conversation_scope ON threads(workspace,meeting,agent,updated DESC);
CREATE INDEX agent_dialogue ON threads(agent,updated DESC) WHERE archived=0 AND private_dialogue=1;

CREATE TABLE thread_models (
  thread TEXT PRIMARY KEY NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  thinking TEXT
) STRICT;

CREATE TABLE draft_models (
  workspace TEXT NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
  address TEXT NOT NULL,
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  thinking TEXT,
  PRIMARY KEY(workspace,address)
) STRICT;

CREATE TABLE recent_chat_models (
  workspace TEXT PRIMARY KEY NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  thinking TEXT
) STRICT;

CREATE TABLE messages (
  thread TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  role TEXT NOT NULL CHECK(role IN ('user','assistant')),
  body TEXT NOT NULL,
  created INTEGER NOT NULL,
  pending_memory INTEGER NOT NULL DEFAULT 0,
  task TEXT REFERENCES tasks(id) ON DELETE SET NULL,
  fresh_session INTEGER NOT NULL DEFAULT 0 CHECK(fresh_session IN (0,1)),
  image_group TEXT,
  steer INTEGER NOT NULL DEFAULT 0 CHECK(steer IN (0,1)),
  compaction TEXT CHECK(compaction IS NULL OR role='assistant'),
  unread_reply TEXT CHECK(unread_reply IS NULL OR role='assistant'),
  agent_turn TEXT CHECK(agent_turn IS NULL OR role='assistant' AND agent_turn IN ('greeting','notice')),
  thread_origin TEXT
    CHECK(thread_origin IS NULL OR (role='user' AND thread_origin='request') OR (role='assistant' AND thread_origin IN ('answer','notice'))),
  thread_run TEXT
) STRICT;
CREATE INDEX thread_messages ON messages(thread);
CREATE INDEX memory_queue ON messages(created,thread) WHERE pending_memory=1;
CREATE INDEX task_messages ON messages(task) WHERE task IS NOT NULL;
CREATE INDEX session_starts ON messages(thread) WHERE fresh_session=1;
CREATE UNIQUE INDEX message_images ON messages(image_group);
CREATE INDEX session_boundaries ON messages(thread) WHERE fresh_session=1 OR compaction IS NOT NULL;
CREATE UNIQUE INDEX unread_replies ON messages(thread) WHERE unread_reply IS NOT NULL;
CREATE INDEX thread_run_answers ON messages(thread_run) WHERE thread_origin='answer';

CREATE TABLE chat_images (
  image_group TEXT NOT NULL REFERENCES messages(image_group) ON DELETE CASCADE,
  ordinal INTEGER NOT NULL,
  jpeg BLOB NOT NULL,
  PRIMARY KEY(image_group,ordinal)
) STRICT;

CREATE TABLE chat_attempts (
  thread TEXT PRIMARY KEY NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  attempt TEXT UNIQUE NOT NULL,
  status TEXT NOT NULL CHECK(status IN ('running','cancelled','interrupted','failed')),
  retryable INTEGER NOT NULL CHECK(retryable IN (0,1))
) STRICT;

CREATE TABLE chat_restarts (
  attempt TEXT PRIMARY KEY NOT NULL REFERENCES chat_attempts(attempt) ON UPDATE CASCADE ON DELETE CASCADE,
  position INTEGER NOT NULL,
  through INTEGER NOT NULL,
  binding TEXT NOT NULL,
  steering INTEGER NOT NULL DEFAULT 0,
  job TEXT UNIQUE REFERENCES thread_runs(id) ON DELETE CASCADE
) STRICT;

CREATE TABLE chat_restart_events (
  thread TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  previous TEXT PRIMARY KEY NOT NULL,
  attempt TEXT UNIQUE NOT NULL,
  position INTEGER NOT NULL,
  created INTEGER NOT NULL
) STRICT;
CREATE INDEX chat_restart_history ON chat_restart_events(thread,position,created);

CREATE TABLE chat_work (
  attempt TEXT PRIMARY KEY NOT NULL,
  thread TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  question INTEGER,
  anchor INTEGER,
  started INTEGER NOT NULL,
  finished INTEGER,
  status TEXT NOT NULL CHECK(status IN ('running','answered','failed','cancelled','interrupted'))
) STRICT;
CREATE INDEX chat_work_by_message ON chat_work(thread,anchor);
CREATE INDEX chat_work_running ON chat_work(thread) WHERE status='running';

CREATE TABLE chat_operations (
  position INTEGER PRIMARY KEY,
  attempt TEXT NOT NULL REFERENCES chat_work(attempt) ON DELETE CASCADE,
  name TEXT NOT NULL,
  summary TEXT,
  status TEXT NOT NULL CHECK(status IN ('running','completed','failed','declined','interrupted'))
) STRICT;
CREATE INDEX operations_by_attempt ON chat_operations(attempt,position);

CREATE TABLE chat_plugins (
  id TEXT PRIMARY KEY NOT NULL,
  name TEXT UNIQUE NOT NULL,
  source TEXT UNIQUE NOT NULL,
  version TEXT NOT NULL,
  enabled INTEGER NOT NULL CHECK(enabled IN (0,1))
) STRICT;

CREATE TABLE chat_plugin_entries (
  id TEXT PRIMARY KEY NOT NULL,
  plugin TEXT NOT NULL REFERENCES chat_plugins(id) ON DELETE CASCADE,
  kind TEXT NOT NULL CHECK(kind IN ('skill','prompt')),
  name TEXT NOT NULL,
  description TEXT NOT NULL,
  body TEXT NOT NULL,
  UNIQUE(plugin,kind,name)
) STRICT;

CREATE TABLE thread_requests (
  parent TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  attempt TEXT NOT NULL,
  request TEXT NOT NULL,
  signature TEXT NOT NULL,
  destination TEXT REFERENCES threads(id) ON DELETE SET NULL,
  run_id TEXT,
  receipt TEXT NOT NULL DEFAULT 'accepted' CHECK(receipt IN ('sending','accepted','declined','unknown')),
  PRIMARY KEY(parent,attempt,request)
) STRICT;

CREATE TABLE thread_runs (
  id TEXT PRIMARY KEY NOT NULL,
  parent TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  attempt TEXT NOT NULL,
  destination TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  prompt TEXT NOT NULL,
  created INTEGER NOT NULL,
  started INTEGER,
  finished INTEGER,
  through INTEGER NOT NULL,
  caller_through INTEGER NOT NULL,
  connection TEXT NOT NULL,
  model TEXT NOT NULL,
  recipient TEXT NOT NULL,
  status TEXT NOT NULL DEFAULT 'queued'
    CHECK(status IN ('queued','running','completed','cancelled','failed','interrupted')),
  delivery TEXT NOT NULL CHECK(delivery IN ('none','pending','received','relaying','notified','held')),
  context_digest TEXT,
  reply_position INTEGER,
  CHECK(destination<>parent)
) STRICT;
CREATE INDEX thread_runs_origin ON thread_runs(parent,destination);
CREATE INDEX thread_runs_queued ON thread_runs(destination) WHERE status='queued';
CREATE INDEX thread_runs_pending ON thread_runs(status,delivery) WHERE status IN ('queued','running') OR delivery IN ('pending','relaying');
CREATE INDEX thread_runs_attempt ON thread_runs(parent,attempt);
CREATE INDEX thread_runs_incoming ON thread_runs(destination);
CREATE INDEX thread_runs_anchor ON thread_runs(parent,coalesce(reply_position,caller_through));

CREATE TABLE delegated_tasks (
  id TEXT PRIMARY KEY NOT NULL,
  parent TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  attempt TEXT NOT NULL,
  request TEXT NOT NULL,
  signature TEXT NOT NULL,
  agent TEXT REFERENCES agents(id) ON DELETE CASCADE,
  agentRevision INTEGER,
  title TEXT NOT NULL,
  prompt TEXT NOT NULL,
  created INTEGER NOT NULL,
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  thinking TEXT,
  connection TEXT NOT NULL,
  recipientProvider TEXT NOT NULL,
  recipientModel TEXT NOT NULL,
  recipientThinking TEXT,
  status TEXT NOT NULL DEFAULT 'queued'
    CHECK(status IN ('queued','running','completed','failed','cancelled','interrupted')),
  delivery TEXT NOT NULL DEFAULT 'pending'
    CHECK(delivery IN ('pending','received','relaying','notified','held')),
  body TEXT,
  summary TEXT,
  anchor INTEGER,
  started INTEGER,
  finished INTEGER,
  UNIQUE(parent,attempt,request)
) STRICT;
CREATE INDEX delegated_by_parent ON delegated_tasks(parent,created);
CREATE INDEX delegated_queue ON delegated_tasks(created) WHERE delivery='pending';
CREATE INDEX delegated_by_anchor ON delegated_tasks(parent,anchor);

CREATE TABLE run_budgets (
  parent TEXT NOT NULL REFERENCES threads(id) ON DELETE CASCADE,
  attempt TEXT NOT NULL,
  used INTEGER NOT NULL CHECK(used BETWEEN 1 AND 12),
  PRIMARY KEY(parent,attempt)
) STRICT;
