import type { Request } from "./request";

export type SelectedMeeting = {
  id: string;
  title: string;
  created: number;
  favorite: boolean;
  trashed: boolean;
  projectId: string | null;
};

export type MeetingAction =
  | { kind: "move"; project: {id: string; name: string} }
  | { kind: "clear" | "favorite" | "unfavorite" | "trash" | "restore" };

export type MeetingSelectionRequests = {
  reviewMeetings: Request<{ids: string[]}, SelectedMeeting[]>;
  organizeMeetings: Request<{expected: SelectedMeeting[]; action: MeetingAction}>;
};

export function requireMeetingSelection(ids: string[]) {
  if (!Array.isArray(ids) || !ids.length || ids.length > 100 || new Set(ids).size !== ids.length ||
      ids.some(id => typeof id !== "string" || !id)) throw new Error("会議を1〜100件選択してください。");
}

export type MeetingChange = Pick<SelectedMeeting, "id"> & Partial<Pick<SelectedMeeting, "projectId" | "favorite" | "trashed">>;

export function meetingChange({id, projectId, favorite, trashed}: SelectedMeeting, action: MeetingAction): MeetingChange | undefined {
  switch (action.kind) {
    case "restore": return trashed ? {id, trashed: false} : undefined;
    case "trash": return !trashed ? {id, trashed: true} : undefined;
    case "favorite": return !favorite ? {id, favorite: true} : undefined;
    case "unfavorite": return favorite ? {id, favorite: false} : undefined;
    case "clear": return projectId === null ? undefined : {id, projectId:null};
    case "move": return projectId === action.project.id ? undefined : {id, projectId:action.project.id};
    default: throw new Error("会議情報を確認してください。");
  }
}
