import type { Database } from "bun:sqlite";
import type { Task } from "../contract/tasks";
import { recentSummaries } from "./review-meetings";

export function weeklyReview(db: Database, workspace: string, task: Task) {
  if (task.thread) return;
  const source = db.query<{until:number; enabled:number|null}, [string,string]>(`SELECT review.until,s.enabled
    FROM task_reviews review LEFT JOIN schedules s ON s.id=review.schedule AND s.agent=? AND s.trigger='weeklyReview'
    WHERE review.task=?`).get(task.agent, task.id);
  if (!source) return;
  if (!source.enabled) throw new Error("週次の振り返りが停止または変更されたため、送信しませんでした。");
  const since = new Date(source.until);
  since.setDate(since.getDate() - 7);
  const rows = db.query<{id:string; title:string; created:number; version:string; summary:string}, [string,number,number]>(`
    SELECT m.id,m.title,m.created,v.id AS version,v.body AS summary FROM meetings m
    JOIN documents d ON d.meeting=m.id AND d.kind='summary' JOIN document_versions v ON v.id=d.current
    LEFT JOIN meeting_info info ON info.meeting=m.id
    WHERE m.workspace=? AND m.created>=? AND m.created<? AND coalesce(info.trashed,0)=0 AND trim(v.body)<>''
    ORDER BY m.created DESC,m.rowid DESC`).iterate(workspace, since.getTime(), source.until);
  const meetings = recentSummaries(db,rows,20);
  return {since: since.getTime(), until: source.until, meetings};
}
