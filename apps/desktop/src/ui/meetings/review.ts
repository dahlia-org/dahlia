import type { Client } from "../../contract/api";
import { unassigned, type Project } from "../../contract/library";
import { meetingChange, type MeetingAction, type MeetingChange, type SelectedMeeting } from "../../contract/meeting-selection";

export type ReviewMode = "projects" | "favorites" | "summary" | "trash" | "restore";
export type Review = {ids:string[];mode:ReviewMode};

export async function reviewSelection(api:Pick<Client,"reviewMeetings">, ids:string[], restoring:boolean) {
  const rows=await api.reviewMeetings({ids});
  if (rows.length!==ids.length || rows.some((row,i)=>row.id!==ids[i] || row.trashed!==restoring))
    throw new Error("選択した会議が変更されました。内容を確認し直してください。");
  return rows;
}

function selectedAction(mode:ReviewMode, projects:Project[], destination:string, favorite:boolean):MeetingAction|undefined {
  if (mode==="summary") return;
  if (mode==="favorites") return {kind:favorite ? "favorite" : "unfavorite"};
  if (mode!=="projects") return {kind:mode};
  if (destination===unassigned) return {kind:"clear"};
  const project=projects.find(item=>item.id===destination);
  if (project) return {kind:"move",project:{id:project.id,name:project.name}};
}

export function previewChanges(expected:SelectedMeeting[]|undefined, mode:ReviewMode, projects:Project[], destination:string, favorite:boolean) {
  const action=selectedAction(mode,projects,destination,favorite);
  const edits=new Map<string,MeetingChange>();
  if (expected && action) for (const row of expected) {
    const edit=meetingChange(row,action);
    if (edit) edits.set(row.id,edit);
  }
  return {action,edits};
}
