export const taskWaitFields = `(SELECT reason FROM held_tasks WHERE task=t.id AND t.status<>'completed') AS hold,
  CASE WHEN t.status='pending' AND t.thread IS NULL THEN
    (SELECT nullif(retryAt,0) FROM calendar_signals WHERE task=t.id) END AS calendarRetryAt,
  t.status='pending' AND t.thread IS NULL AND EXISTS (
    SELECT 1 FROM waiting_transcripts w WHERE w.task=t.id) AS waiting`;
