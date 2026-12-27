ALTER TABLE schedules ADD COLUMN automation TEXT;
ALTER TABLE task_schedules ADD COLUMN automation TEXT;
CREATE TABLE schedule_results(
  task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  occurred INTEGER NOT NULL,
  handled INTEGER
) STRICT;
