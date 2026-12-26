import type { Database } from "bun:sqlite";
import type { LibraryRequests } from "../contract/library";
import { meetingChange, requireMeetingSelection, type MeetingChange, type SelectedMeeting } from "../contract/meeting-selection";

export function isMeetingVisible(db: Database, workspace: string, meeting: string) {
  return !!db.query<{"1":number}, [string,string]>(`SELECT 1 FROM meetings m LEFT JOIN meeting_info i ON i.meeting=m.id
    WHERE m.id=? AND m.workspace=? AND coalesce(i.trashed,0)=0`).get(meeting,workspace);
}

type Row = Pick<SelectedMeeting, "id" | "title" | "created"> & {favorite: number; trashed: number; projectId: string | null};

function selectedRows(db: Database, workspace: string, ids: string[]) {
  return db.query<Row, [string,string]>(`SELECT m.id,m.title,m.created,i.favorite,i.trashed,m.project_id AS projectId
    FROM json_each(?) selection JOIN meetings m ON m.id=selection.value
    LEFT JOIN meeting_info i ON i.meeting=m.id WHERE m.workspace=? ORDER BY selection.key`).all(JSON.stringify(ids), workspace);
}

export function projectMemberships(db: Database, workspace: string, ids: string[]) {
  if (!ids.length) return [];
  const rows = selectedRows(db, workspace, ids);
  if (rows.length !== ids.length || rows.some(row => row.trashed)) throw new Error("Unavailable meeting");
  return rows.map(({id, title, created, projectId}) => ({id, title, created, projectId}));
}

export function reviewMeetings(db: Database, workspace: string, ids: string[]): SelectedMeeting[] {
  requireMeetingSelection(ids);
  const rows = selectedRows(db, workspace, ids);
  if (rows.length !== ids.length) throw new Error("会議が見つかりません。");
  return rows.map(row => ({...row, favorite: !!row.favorite, trashed: !!row.trashed}));
}

function unchanged(current: SelectedMeeting, expected: SelectedMeeting) {
  return current.id === expected.id && current.title === expected.title && current.created === expected.created &&
    current.trashed === expected.trashed && current.favorite === expected.favorite && current.projectId === expected.projectId;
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
    if (action.kind === "move") {
      const project = action.project;
      if (typeof project?.id !== "string" || typeof project.name !== "string" || !db.query<{"1":number}, [string,string,string]>(`SELECT 1 FROM projects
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
