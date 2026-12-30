CREATE TABLE personal_schedules (
  id TEXT PRIMARY KEY NOT NULL,
  workspace TEXT NOT NULL REFERENCES workspaces(id),
  draft TEXT NOT NULL,
  revision INTEGER NOT NULL DEFAULT 1,
  enabled INTEGER NOT NULL DEFAULT 1,
  due INTEGER,
  zone TEXT NOT NULL,
  anchor INTEGER NOT NULL,
  lastDay INTEGER,
  status TEXT NOT NULL DEFAULT 'ready',
  thread TEXT REFERENCES threads(id) ON DELETE SET NULL
) STRICT;
