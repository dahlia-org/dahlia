import { summaryDocumentSchema } from "../contract/summary-document";
import type { Store } from "../storage/store";
import { content, string, text, tool, type Args } from "./tool-input";

const definition = tool("update_meeting_summary",
  "Correct an existing summary using the entire structured_summary and expected_summary_version from get_meetings. Preserve IDs and references. Alternatively send Markdown body and base (null only for creation). Never mix the two forms. Embed visible screenshots from this meeting as image blocks or ![description](dahlia://images/<screenshot_id>) in Markdown. Use mermaid as the code block language for diagrams.",
  {meeting_id:text, expected_summary_version:text, structured_summary:summaryDocumentSchema, base:{type:["string","null"]}, body:text},
  ["meeting_id"]);

const structured = ["expected_summary_version", "structured_summary"];
const markdown = ["base", "body"];
function exclusive(required: string[], forbidden: string[]) {
  return {required, not:{anyOf:forbidden.map(key => ({required:[key]}))}};
}

export const summaryWriteTool = {...definition, inputSchema:{...definition.inputSchema,
  oneOf:[exclusive(structured, markdown), exclusive(markdown, structured)]}};

type SummaryStore = Pick<Store,"summaryDocuments"|"published"|"documents">;

export function updateSummary(store: SummaryStore, args: Args, changed: (id:string, kind:"content" | "meeting") => void) {
  const id = string(args.meeting_id);
  if ("structured_summary" in args || "expected_summary_version" in args) {
    if ("base" in args || "body" in args) throw new Error("Invalid summary arguments");
    const result = store.summaryDocuments.correct(id, string(args.expected_summary_version), args.structured_summary);
    if (result.changed) changed(id, "meeting");
    return {...content(result), structuredContent:result};
  }
  store.published.requireVisibleMeeting(id);
  const body = string(args.body);
  const base = args.base === null ? null : string(args.base);
  const page = store.documents.save({id, kind:"summary", base, body}, "Local MCP");
  if (page.current !== base) changed(id, "content");
  return content({revision:page.current});
}
