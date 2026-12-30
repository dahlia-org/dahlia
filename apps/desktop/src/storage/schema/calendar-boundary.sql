ALTER TABLE task_events ADD COLUMN watchSince INTEGER;
-- Older receipts only have the current watch, which may have restarted since collection.
UPDATE task_events SET watchSince=(SELECT since FROM calendar_watches WHERE schedule=task_events.schedule)
  WHERE phase LIKE 'end:%';
