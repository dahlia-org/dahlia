CREATE TABLE workspaces (
  id TEXT PRIMARY KEY NOT NULL,
  personal INTEGER NOT NULL CHECK(personal IN (0,1))
) STRICT;
CREATE UNIQUE INDEX personal_workspace ON workspaces(personal) WHERE personal=1;

CREATE TABLE preferences (
  workspace TEXT PRIMARY KEY REFERENCES workspaces(id),
  value TEXT NOT NULL
) STRICT;

CREATE TABLE projects (
  id TEXT PRIMARY KEY NOT NULL,
  workspace TEXT NOT NULL REFERENCES workspaces(id),
  name TEXT NOT NULL COLLATE NOCASE,
  instructions TEXT NOT NULL,
  UNIQUE(workspace,name)
) STRICT;

CREATE TABLE project_pins (
  project TEXT PRIMARY KEY NOT NULL REFERENCES projects(id) ON DELETE CASCADE
) STRICT;

CREATE TABLE project_appearances (
  project TEXT PRIMARY KEY NOT NULL REFERENCES projects(id) ON DELETE CASCADE,
  icon TEXT NOT NULL,
  color TEXT NOT NULL
) STRICT;

CREATE TABLE meetings (
  id TEXT PRIMARY KEY NOT NULL,
  workspace TEXT NOT NULL REFERENCES workspaces(id),
  title TEXT NOT NULL,
  created INTEGER NOT NULL,
  note TEXT NOT NULL DEFAULT '',
  project_id TEXT REFERENCES projects(id) ON DELETE SET NULL
) STRICT;
CREATE INDEX meetings_date ON meetings(workspace,created);
CREATE INDEX meetings_project ON meetings(project_id,workspace);

CREATE TABLE meeting_info (
  meeting TEXT PRIMARY KEY NOT NULL REFERENCES meetings(id),
  favorite INTEGER NOT NULL DEFAULT 0,
  trashed INTEGER NOT NULL DEFAULT 0,
  participants TEXT NOT NULL DEFAULT ''
) STRICT;

CREATE TABLE meeting_labels (
  meeting TEXT PRIMARY KEY NOT NULL REFERENCES meetings(id) ON DELETE CASCADE,
  description TEXT NOT NULL,
  tags TEXT NOT NULL,
  revision TEXT NOT NULL
) STRICT;

CREATE TABLE calendar_links (
  meeting TEXT PRIMARY KEY NOT NULL REFERENCES meetings(id),
  event TEXT NOT NULL,
  series TEXT NOT NULL,
  start INTEGER NOT NULL,
  end INTEGER NOT NULL,
  url TEXT NOT NULL,
  title TEXT NOT NULL,
  participants TEXT NOT NULL,
  attendees TEXT CHECK(attendees IS NULL OR json_type(attendees)='array'),
  UNIQUE(event,start)
) STRICT;
CREATE INDEX series_history ON calendar_links(series,start DESC) WHERE series<>'';

CREATE TABLE auto_record (
  event TEXT NOT NULL,
  start INTEGER NOT NULL,
  provider TEXT NOT NULL DEFAULT 'mac' CHECK(provider IN ('mac','google')),
  PRIMARY KEY(event,start)
) STRICT;

CREATE TABLE recent_meetings (
  position INTEGER PRIMARY KEY,
  id TEXT UNIQUE NOT NULL REFERENCES meetings(id) ON DELETE CASCADE
) STRICT;

CREATE TABLE recent_projects (
  position INTEGER PRIMARY KEY,
  id TEXT UNIQUE NOT NULL REFERENCES projects(id) ON DELETE CASCADE
) STRICT;

CREATE TABLE recordings (
  id TEXT PRIMARY KEY NOT NULL,
  meeting TEXT NOT NULL REFERENCES meetings(id),
  created INTEGER NOT NULL,
  started INTEGER,
  ended INTEGER,
  status TEXT NOT NULL CHECK(status IN ('recording','finished','interrupted','legacy')),
  source TEXT NOT NULL DEFAULT 'both' CHECK(source IN ('both','mic','system')),
  batch_completed_at INTEGER,
  UNIQUE(meeting,id)
) STRICT;
CREATE INDEX recordings_by_meeting ON recordings(meeting,created);

CREATE TABLE audio_segments (
  id TEXT PRIMARY KEY NOT NULL,
  recording TEXT NOT NULL REFERENCES recordings(id),
  source TEXT NOT NULL CHECK(source IN ('mic','system')),
  ordinal INTEGER NOT NULL,
  filename TEXT NOT NULL,
  start_ms INTEGER,
  UNIQUE(recording,source,ordinal)
) STRICT;

CREATE TABLE audio_retention (
  recording TEXT PRIMARY KEY NOT NULL REFERENCES recordings(id),
  completed INTEGER NOT NULL,
  identity TEXT NOT NULL,
  pending INTEGER NOT NULL DEFAULT 0
) STRICT;

CREATE TABLE transcription_attempts (
  recording TEXT PRIMARY KEY NOT NULL REFERENCES recordings(id),
  attempt TEXT NOT NULL UNIQUE,
  status TEXT NOT NULL CHECK(status IN ('running','cancelled','failed','stalled','interrupted')),
  locale TEXT NOT NULL,
  stall_minutes INTEGER NOT NULL CHECK(stall_minutes BETWEEN 1 AND 3),
  dismissed INTEGER NOT NULL DEFAULT 0,
  language_detection TEXT NOT NULL DEFAULT '"off"'
) STRICT;

CREATE TABLE transcripts (
  id TEXT PRIMARY KEY NOT NULL,
  recording TEXT NOT NULL UNIQUE REFERENCES recordings(id),
  current_revision TEXT,
  FOREIGN KEY(id,current_revision) REFERENCES transcript_revisions(transcript,id)
) STRICT;

CREATE TABLE transcript_revisions (
  id TEXT PRIMARY KEY NOT NULL,
  transcript TEXT NOT NULL REFERENCES transcripts(id),
  created INTEGER,
  UNIQUE(transcript,id)
) STRICT;

CREATE TABLE transcript_segments (
  id TEXT PRIMARY KEY NOT NULL,
  revision TEXT NOT NULL REFERENCES transcript_revisions(id),
  ordinal INTEGER NOT NULL,
  source TEXT CHECK(source IN ('mic','system')),
  start_ms INTEGER,
  end_ms INTEGER,
  text TEXT NOT NULL,
  UNIQUE(revision,ordinal)
) STRICT;

CREATE TABLE live_utterances (
  recording TEXT NOT NULL REFERENCES recordings(id),
  source TEXT NOT NULL CHECK(source IN ('mic','system')),
  start_ms INTEGER NOT NULL,
  end_ms INTEGER NOT NULL,
  text TEXT NOT NULL
) STRICT;
CREATE INDEX live_by_recording ON live_utterances(recording);

CREATE TABLE live_revisions (
  revision TEXT PRIMARY KEY NOT NULL REFERENCES transcript_revisions(id)
) STRICT;

CREATE TABLE meeting_notes (
  meeting TEXT PRIMARY KEY NOT NULL REFERENCES meetings(id),
  checkpoint TEXT NOT NULL
) STRICT;

CREATE TABLE document_versions (
  id TEXT PRIMARY KEY NOT NULL,
  meeting TEXT NOT NULL REFERENCES meetings(id),
  kind TEXT NOT NULL CHECK(kind IN ('summary','canvas')),
  body TEXT NOT NULL,
  created INTEGER NOT NULL,
  origin TEXT NOT NULL,
  UNIQUE(meeting,kind,id)
) STRICT;

CREATE TABLE documents (
  meeting TEXT NOT NULL,
  kind TEXT NOT NULL,
  current TEXT NOT NULL,
  change_token TEXT,
  PRIMARY KEY(meeting,kind),
  FOREIGN KEY(meeting,kind,current) REFERENCES document_versions(meeting,kind,id)
) STRICT;

CREATE TABLE summary_documents (
  document TEXT PRIMARY KEY NOT NULL REFERENCES document_versions(id) ON DELETE CASCADE,
  payload TEXT NOT NULL
) STRICT;

CREATE TABLE summary_generations (
  document TEXT PRIMARY KEY NOT NULL REFERENCES document_versions(id),
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  detail TEXT NOT NULL,
  language TEXT NOT NULL
) STRICT;

CREATE TABLE summary_sources (
  document TEXT NOT NULL REFERENCES summary_generations(document),
  revision TEXT NOT NULL REFERENCES transcript_revisions(id),
  PRIMARY KEY(document,revision)
) STRICT;

CREATE TABLE summary_requests (
  document TEXT NOT NULL PRIMARY KEY REFERENCES summary_generations(document),
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  thinking TEXT,
  images INTEGER NOT NULL CHECK(images BETWEEN 0 AND 8),
  described INTEGER NOT NULL CHECK(described>=0),
  failed INTEGER NOT NULL CHECK(failed>=0),
  timed_out INTEGER NOT NULL CHECK(timed_out>=0),
  CHECK(described+failed+timed_out<=images)
) STRICT;

CREATE TABLE summary_efforts (
  document TEXT NOT NULL PRIMARY KEY REFERENCES summary_generations(document),
  thinking TEXT NOT NULL CHECK(thinking IN ('off','minimal','low','medium','high','xhigh','max'))
) STRICT;

CREATE TABLE summary_exports (
  document TEXT PRIMARY KEY NOT NULL REFERENCES document_versions(id) ON DELETE CASCADE,
  token TEXT NOT NULL,
  path TEXT NOT NULL,
  identity TEXT NOT NULL
) STRICT;

CREATE TABLE screenshots (
  id TEXT PRIMARY KEY NOT NULL,
  meeting TEXT NOT NULL REFERENCES meetings(id),
  created INTEGER NOT NULL,
  jpeg BLOB NOT NULL,
  recording TEXT,
  offset_ms INTEGER,
  FOREIGN KEY(meeting,recording) REFERENCES recordings(meeting,id)
) STRICT;
CREATE INDEX shots_by_meeting ON screenshots(meeting,created);
CREATE INDEX shots_by_date ON screenshots(created);
CREATE INDEX shots_by_recording ON screenshots(recording) WHERE recording IS NOT NULL;

CREATE TABLE shot_info (
  shot TEXT PRIMARY KEY NOT NULL REFERENCES screenshots(id),
  caption TEXT NOT NULL,
  hidden INTEGER NOT NULL
) STRICT;

CREATE TABLE shot_edits (
  shot TEXT PRIMARY KEY NOT NULL REFERENCES screenshots(id),
  version INTEGER NOT NULL,
  crop TEXT,
  jpeg BLOB,
  recognized_text TEXT NOT NULL,
  CHECK((crop IS NULL)=(jpeg IS NULL))
) STRICT;

CREATE TABLE image_consent (
  workspace TEXT PRIMARY KEY REFERENCES workspaces(id),
  since INTEGER NOT NULL,
  connection TEXT NOT NULL
) STRICT;

CREATE TABLE image_jobs (
  shot TEXT PRIMARY KEY REFERENCES screenshots(id) ON DELETE CASCADE,
  token TEXT NOT NULL UNIQUE,
  stage TEXT NOT NULL CHECK(stage IN ('device','model')),
  status TEXT NOT NULL,
  attempts INTEGER NOT NULL DEFAULT 0,
  due INTEGER NOT NULL DEFAULT 0,
  destination TEXT,
  CHECK(stage='device' OR destination IS NOT NULL)
) STRICT;
CREATE INDEX image_ready ON image_jobs(stage,status,due);

CREATE TABLE shot_analysis (
  shot TEXT PRIMARY KEY REFERENCES shot_edits(shot) ON DELETE CASCADE,
  provider TEXT NOT NULL,
  model TEXT NOT NULL,
  local_text TEXT NOT NULL,
  generated_caption TEXT,
  model_text TEXT NOT NULL
) STRICT;

CREATE TRIGGER recent_project_INSERT AFTER INSERT ON meetings
  WHEN new.project_id IS NOT NULL BEGIN
    INSERT INTO recent_projects(id) VALUES(new.project_id) ON CONFLICT(id) DO UPDATE SET position=excluded.position;
  END;

CREATE TRIGGER recent_project_UPDATE AFTER UPDATE OF project_id ON meetings
  WHEN old.project_id IS NOT new.project_id BEGIN
    INSERT INTO recent_projects(id) SELECT id FROM projects WHERE id=old.project_id
      ON CONFLICT(id) DO UPDATE SET position=excluded.position;
    INSERT INTO recent_projects(id) SELECT id FROM projects WHERE id=new.project_id
      ON CONFLICT(id) DO UPDATE SET position=excluded.position;
  END;
