import type { Database } from "bun:sqlite";
import type { LibraryRequests } from "../contract/library";
import { meetingChange, requireMeetingSelection, type MeetingChange, type SelectedMeeting } from "../contract/meeting-selection";

type Row = Pick<SelectedMeeting, "id" | "title" | "created"> & {favorite: number; trashed: number; projects: string};

export function reviewMeetings(db: Database, workspace: string, ids: string[]): SelectedMeeting[] {
  requireMeetingSelection(ids);
  const rows = db.query<Row, [string, string]>(`SELECT m.id,m.title,m.created,i.favorite,i.trashed,
    (SELECT json_group_array(project ORDER BY project) FROM meeting_projects WHERE meeting=m.id) AS projects
    FROM json_each(?) selection JOIN meetings m ON m.id=selection.value
    LEFT JOIN meeting_info i ON i.meeting=m.id WHERE m.workspace=? ORDER BY selection.key`).all(JSON.stringify(ids), workspace);
  if (rows.length !== ids.length) throw new Error("会議が見つかりません。");
  return rows.map(row => ({...row, favorite: !!row.favorite, trashed: !!row.trashed, projects: JSON.parse(row.projects)}));
}

function unchanged(current: SelectedMeeting, expected: SelectedMeeting) {
  return current.id === expected.id && current.title === expected.title && current.created === expected.created &&
    current.trashed === expected.trashed && current.favorite === expected.favorite && Array.isArray(expected.projects) &&
    current.projects.length === expected.projects.length && current.projects.every((id, index) => id === expected.projects[index]);
}

export function organizeMeetings(db: Database, workspace: string, {expected, action}: LibraryRequests["organizeMeetings"]["params"],
  organize: (fields: MeetingChange) => void) {
  if (!Array.isArray(expected) || expected.length > 100 || !action) throw new Error("会議情報を確認してください。");
  return db.transaction(() => {
    const ids = expected.map(row => row?.id);
    const current = reviewMeetings(db, workspace, ids);
    if (current.some((row, index) => !unchanged(row, expected[index]!) || row.trashed !== (action.kind === "restore"))) {
      throw new Error("選択した会議が変更されました。内容を確認し直してください。");
    }
    if (action.kind === "add" || action.kind === "remove" || action.kind === "move") {
      const project = action.project;
      if (typeof project?.id !== "string" || typeof project.name !== "string" || !db.query(`SELECT 1 FROM projects
        WHERE workspace=? AND id=? AND name=? COLLATE BINARY`).get(workspace, project.id, project.name)) {
        throw new Error("プロジェクトが変更されました。開き直してください。");
      }
    }
    const changed: string[] = [];
    for (const row of current) {
      const fields = meetingChange(row, action);
      if (fields) {
        organize(fields);
        changed.push(row.id);
      }
    }
    return changed;
  })();
}
