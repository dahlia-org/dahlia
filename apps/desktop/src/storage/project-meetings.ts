import type { Database } from "bun:sqlite";
import { unassigned, projectPageSize, type LibraryRequests, type ProjectActivity, type ProjectDay, type ProjectMeeting } from "../contract/library";

const memberships = `SELECT m.project_id,m.id,m.title,
  coalesce((SELECT min(r.started) FROM recordings r WHERE r.meeting=m.id),m.created) AS date
  FROM meetings m LEFT JOIN meeting_info i ON i.meeting=m.id
  WHERE m.workspace=? AND coalesce(i.trashed,0)=0`;

const invalid = () => new Error("検索条件を確認してください。");

function endOfRange(start: number, unit: "day" | "month") {
  if (!Number.isSafeInteger(start)) throw invalid();
  const first = new Date(start);
  const year = first.getFullYear(), month = first.getMonth();
  const day = unit === "month" ? 1 : first.getDate();
  if (start !== new Date(year, month, day).getTime()) throw invalid();
  const end = unit === "month" ? new Date(year, month + 1, 1) : new Date(year, month, day + 1);
  if (!Number.isFinite(end.getTime())) throw invalid();
  return end.getTime();
}

export function projectActivity(db: Database, workspace: string) {
  return db.query<ProjectActivity, [string]>(`SELECT project_id id,count(*) count,max(date) latest
    FROM (${memberships}) WHERE project_id IS NOT NULL GROUP BY project_id`).all(workspace);
}

export function projectMeetings(db: Database, workspace: string, {id, day, offset}: LibraryRequests["projectMeetings"]["params"]) {
  if (typeof id !== "string" || !id || !Number.isSafeInteger(offset) || offset < 0) throw invalid();
  const bounds:[]|[number,number] = day === undefined ? [] : [day, endOfRange(day, "day")];
  const rows = db.query<ProjectMeeting, [string,string|null,number,number] | [string,string|null,number,number,number,number]>(`SELECT id,title,date FROM (${memberships} AND m.project_id IS ?)
    ${day === undefined ? "" : "WHERE date>=? AND date<?"} ORDER BY date DESC,id DESC LIMIT ? OFFSET ?`)
    .all(workspace, id === unassigned ? null : id, ...bounds, projectPageSize + 1, offset);
  return {items: rows.slice(0, projectPageSize), more: rows.length > projectPageSize};
}

export function projectMonth(db: Database, workspace: string, {id, month}: LibraryRequests["projectMonth"]["params"]) {
  if (typeof id !== "string" || !id) throw invalid();
  const until = endOfRange(month, "month");
  const start = new Date(month);
  const boundaries = Array.from({length: new Date(until - 1).getDate()}, (_, index) =>
    new Date(start.getFullYear(), start.getMonth(), index + 1).getTime());
  type Row = ProjectMeeting & Pick<ProjectDay, "day" | "count">;
  const rows = db.query<Row, [string,string|null,number,number,string]>(`WITH members AS MATERIALIZED (
      SELECT id,date FROM (${memberships} AND m.project_id IS ?) WHERE date>=? AND date<?),
    days AS (SELECT id,date,(SELECT max(key)+1 FROM json_each(?) WHERE value<=date) day FROM members),
    ranked AS (SELECT *,count(*) OVER (PARTITION BY day) count,
      row_number() OVER (PARTITION BY day ORDER BY date DESC,id DESC) position FROM days)
    SELECT day,count,ranked.id,m.title,date FROM ranked JOIN meetings m ON m.id=ranked.id
    WHERE position<=3 ORDER BY day,position`).all(workspace, id === unassigned ? null : id, month, until, JSON.stringify(boundaries));
  const days = new Map<number, ProjectDay>();
  for (const {day, count, ...meeting} of rows) {
    const entry: ProjectDay = days.get(day) ?? {day, count, meetings: []};
    entry.meetings.push(meeting);
    days.set(day, entry);
  }
  return [...days.values()];
}
