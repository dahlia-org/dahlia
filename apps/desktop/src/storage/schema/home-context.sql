-- Only new requests use Home. Keep the same scope when dispatching queued work.
ALTER TABLE schedules ADD COLUMN homeContext INTEGER NOT NULL DEFAULT 0;
ALTER TABLE agent_reminders ADD COLUMN homeContext INTEGER NOT NULL DEFAULT 0;
ALTER TABLE tasks ADD COLUMN homeContext INTEGER NOT NULL DEFAULT 0;
