import type { Store } from "../storage/store";
import { content, string, text, tool, type Args } from "./tool-input";

type MeetingReadStore = Pick<Store,"published"|"library"|"feed"|"summaryDocuments"|"documents"|"workspace">;

const meeting_ids = {type:"array", items:text, minItems:1, maxItems:5, uniqueItems:true};
export const meetingReadTool = tool("get_meetings", "Read up to five meetings, participants, calendar invitees, Markdown summary and current transcript revisions. Invitations do not establish attendance.", {meeting_ids});
export const mcpMeetingReadTool = tool("get_meetings",
  "Read up to five meetings in request order. Calendar invitees are not proof of attendance. Set summary_format to markdown for reading or structured for editing. Check errors for missing IDs.",
  {meeting_ids, summary_format:{type:"string", enum:["markdown", "structured"], default:"markdown"}}, ["meeting_ids"]);

function meetingIds(args: Args) {
  const values = args.meeting_ids;
  if (!Array.isArray(values) || !values.length || values.length > 5 || new Set(values).size !== values.length) {
    throw new Error("Invalid meeting selection");
  }
  return values.map(string);
}

function readMeeting(store: MeetingReadStore, id: string, structured = false) {
  const meeting = store.published.findMeeting(id);
  if (!meeting) return;
  const metadata = store.library.metadata(id);
  const snapshot = store.feed.snapshot(id);
  if (!snapshot) return;
  const recordings = snapshot.sessions.map(row => ({id:row.id, revision:row.revision}));
  const attendees = metadata.event && store.library.attendees(id,metadata.event).map(({email,displayName}) => ({email,display_name:displayName}));
  const details = {meeting, participants:metadata.participants, project_id:metadata.projectId, attendees, recordings};
  if (structured) return {...details, ...store.summaryDocuments.read(id)};
  const summary = store.documents.read({id, kind:"summary"});
  return {...details, summary:summary.body, revision:summary.current};
}

type MeetingRead = NonNullable<ReturnType<typeof readMeeting>>;
type ReadError = {index:number; id:string; code:"invalid_id" | "not_found" | "unreadable"};

function flatMeeting({meeting, ...details}: MeetingRead) {
  return {...meeting, ...details};
}

export function chatMeetings(store: MeetingReadStore, args: Args) {
  return content(meetingIds(args).map(id => {
    const item = readMeeting(store, id);
    if (!item) throw new Error("Unavailable meeting");
    return flatMeeting(item);
  }));
}

export function mcpMeetings(store: MeetingReadStore, args: Args) {
  const {summary_format = "markdown"} = args;
  if (summary_format !== "markdown" && summary_format !== "structured") throw new Error("Invalid summary format");
  const rows: MeetingRead[] = [];
  const errors: ReadError[] = [];
  for (const [index, id] of meetingIds(args).entries()) {
    if (!id.trim()) {
      errors.push({index, id, code:"invalid_id"});
      continue;
    }
    try {
      const row = readMeeting(store, id, summary_format === "structured");
      if (row) rows.push(row);
      else errors.push({index, id, code:"not_found"});
    } catch { errors.push({index, id, code:"unreadable"}); }
  }
  const workspace = {id:store.workspace, name:"Personal"};
  const structuredContent = {meetings:rows.map(row => ({workspace, ...row})), errors};
  const response = args.summary_format || errors.length ? structuredContent : rows.map(flatMeeting);
  return {...content(response), structuredContent, isError:rows.length ? undefined : true};
}
