CREATE TABLE calendar_watches (
  schedule TEXT PRIMARY KEY NOT NULL REFERENCES schedules(id) ON DELETE CASCADE,
  since INTEGER NOT NULL,
  until INTEGER,
  known TEXT
) STRICT;

CREATE TRIGGER resume_calendar_watches AFTER UPDATE OF paused ON agents
WHEN old.paused=1 AND new.paused=0 BEGIN
  UPDATE calendar_watches SET since=CAST(unixepoch('subsec')*1000 AS INTEGER),until=NULL,known=NULL
    WHERE schedule IN (SELECT id FROM schedules WHERE agent=new.id);
END;

ALTER TABLE task_events RENAME TO previous_task_events;
CREATE TABLE task_events (
  task TEXT PRIMARY KEY NOT NULL REFERENCES tasks(id) ON DELETE CASCADE,
  schedule TEXT NOT NULL,
  event TEXT NOT NULL,
  start INTEGER NOT NULL,
  series TEXT NOT NULL,
  phase TEXT NOT NULL DEFAULT '',
  UNIQUE(schedule,event,start,phase)
) STRICT;
INSERT INTO task_events(task,schedule,event,start,series)
  SELECT task,schedule,event,start,series FROM previous_task_events;
DROP TABLE previous_task_events;
