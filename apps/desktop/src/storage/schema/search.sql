CREATE TABLE search_generations (
  slot INTEGER PRIMARY KEY CHECK(slot IN (0,1)),
  active INTEGER NOT NULL,
  system TEXT,
  user TEXT
) STRICT;
CREATE UNIQUE INDEX current_search_generation ON search_generations(active) WHERE active=1;

CREATE TABLE search_preference (
  id INTEGER PRIMARY KEY CHECK(id=1),
  system TEXT
) STRICT;

CREATE TABLE search_jobs (
  slot INTEGER NOT NULL REFERENCES search_generations(slot) ON DELETE CASCADE,
  kind TEXT NOT NULL,
  target TEXT NOT NULL,
  ticket TEXT NOT NULL DEFAULT (hex(randomblob(8))),
  attempts INTEGER NOT NULL DEFAULT 0,
  UNIQUE(slot,kind,target)
) STRICT;
CREATE INDEX pending_search ON search_jobs(slot,attempts);

CREATE TABLE search_revision (
  id INTEGER PRIMARY KEY CHECK(id=1),
  value INTEGER NOT NULL,
  source INTEGER NOT NULL DEFAULT 0
) STRICT;

CREATE TABLE ranking_samples (
  workspace TEXT PRIMARY KEY NOT NULL REFERENCES workspaces(id) ON DELETE CASCADE,
  generated INTEGER NOT NULL,
  meetings TEXT NOT NULL,
  queries INTEGER NOT NULL,
  fingerprint TEXT NOT NULL
) STRICT;

CREATE TRIGGER revision_search_jobs_DELETE AFTER DELETE ON search_jobs
  WHEN EXISTS(SELECT 1 FROM search_generations WHERE slot=old.slot AND active=1)
  BEGIN UPDATE search_revision SET value=value+1 WHERE id=1; END;

CREATE TRIGGER revision_search_generations_UPDATE AFTER UPDATE OF active ON search_generations
  BEGIN UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1; END;

CREATE TRIGGER revision_calendar_attendees AFTER UPDATE OF attendees ON calendar_links
  BEGIN UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1; END;

CREATE TRIGGER revision_meeting_project AFTER UPDATE OF project_id ON meetings
  BEGIN UPDATE search_revision SET value=value+1,source=source+1 WHERE id=1; END;
