import type { Request } from "./request";

export type SelectedMeeting = {
  id: string;
  title: string;
  created: number;
  favorite: boolean;
  trashed: boolean;
  projects: string[];
};

export type MeetingAction =
  | { kind: "add" | "remove" | "move"; project: {id: string; name: string} }
  | { kind: "clear" | "favorite" | "unfavorite" | "trash" | "restore" };

export type MeetingSelectionRequests = {
  reviewMeetings: Request<{ids: string[]}, SelectedMeeting[]>;
  organizeMeetings: Request<{expected: SelectedMeeting[]; action: MeetingAction}>;
};

export function requireMeetingSelection(ids: string[]) {
  if (!Array.isArray(ids) || !ids.length || ids.length > 100 || new Set(ids).size !== ids.length ||
      ids.some(id => typeof id !== "string" || !id)) throw new Error("会議を1〜100件選択してください。");
}

export type MeetingChange = Pick<SelectedMeeting, "id"> & Partial<Pick<SelectedMeeting, "projects" | "favorite" | "trashed">>;

export function meetingChange({id, projects, favorite, trashed}: SelectedMeeting, action: MeetingAction): MeetingChange | undefined {
  switch (action.kind) {
    case "restore": return trashed ? {id, trashed: false} : undefined;
    case "trash": return !trashed ? {id, trashed: true} : undefined;
    case "favorite": return !favorite ? {id, favorite: true} : undefined;
    case "unfavorite": return favorite ? {id, favorite: false} : undefined;
    case "clear": return projects.length ? {id, projects: []} : undefined;
    case "add": return projects.includes(action.project.id) ? undefined : {id, projects: [...projects, action.project.id]};
    case "remove": return projects.includes(action.project.id) ? {id, projects: projects.filter(key => key !== action.project.id)} : undefined;
    case "move": return projects.length === 1 && projects[0] === action.project.id ? undefined : {id, projects: [action.project.id]};
    default: throw new Error("会議情報を確認してください。");
  }
}
