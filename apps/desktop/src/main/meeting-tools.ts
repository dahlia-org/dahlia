import { readCanvasTool, writeCanvasTool } from "./canvas-tools";
import type { Store } from "../storage/store";
import type { ToolAccess } from "../contract/provider";
import { imageFormat, screenshotFormats } from "../contract/screenshot-format";
import { allowsMeetingTool, type AgentToolPolicy } from "../contract/agent-tools";
import { chatMeetings, mcpMeetingReadTool, meetingReadTool } from "./meeting-read";
import { summaryWriteTool } from "./mcp-summary";
import { content, dates, elapsedFilters, index, indexedSearchPage, pagination, position, string, term, text, tool, validCall, type Args } from "./tool-input";

export const searchTools = [
  tool("query_meetings","Search meeting and calendar titles, descriptions, tags and current summaries. Use simple for a literal substring excluding summary bodies. Filter by calendar attendee, series UID, dates or project. Follow next_cursor or next_offset, not both.",
    {query:{...text,maxLength:1024},simple:{type:"boolean",default:false},project_id:text,project:text,ical_uid:text,
      attendee:{...text,description:"Part of a calendar invitee's name or email, not proof of attendance."},
      offset:index,...dates,...pagination,limit:{...pagination.limit,default:25}},[]),
  tool("query_projects","List project IDs and names.",{}),
  meetingReadTool,
  tool("get_meeting_transcript","Read a finalized recording revision from get_meetings; continue with next.ordinal and next.offset.",
    {meeting_id:text,revision:text,ordinal:index,offset:index},["meeting_id","revision"]),
];
export const canvasImageTool=tool("get_meeting_canvas_image","Render the current Canvas, optionally cropped to one node or group ID.",
  {meeting_id:text,crop:text,format:{type:"string",enum:["png","jpeg","webp"]}},["meeting_id"]);
export const readTools = [
  ...searchTools.filter(item=>item.name==="query_meetings"),
  mcpMeetingReadTool,
  tool("get_meeting_transcript","Read saved speech across recordings; resume with next_after. Alternatively read the current revision of a single recording with ordinal and offset.",
    {meeting_id:text,workspace_id:text,revision:text,ordinal:index,offset:index,after:text,cursor:text,wait:{type:"boolean"},
      ...elapsedFilters,limit:{type:"integer",minimum:1,maximum:500}},["meeting_id"]),
  readCanvasTool,
  tool("get_screenshot","Read one visible screenshot as WebP, JPEG or PNG.",{meeting_id:text,screenshot_id:text}),
];
export const writeTools = [
  summaryWriteTool,
  writeCanvasTool,
];

type MeetingQueryStore = Pick<Store,"workspace"|"searchIndex"|"library"|"published">;
type MeetingToolStore = Pick<Store,"workspace"|"library"|"published"|"feed"|"summaryDocuments"|"documents"|"lines"|"imageBytes">;
export type MeetingSearchStore = MeetingQueryStore & MeetingToolStore;

export async function queryMeetings(store:MeetingQueryStore, args:Args, signal:AbortSignal) {
  const {simple = false} = args;
  if (typeof simple !== "boolean") throw new Error("Invalid search mode");
  const query = term(args.query);
  const {offset,limit,from,until,finish}=indexedSearchPage("query_meetings",store.workspace,args,25,store.searchIndex);
  const page=await store.library.searchPublished({query,offset,from,until,
    project:term(args.project_id),series:term(args.ical_uid)}, {simple,attendee:term(args.attendee),projectName:term(args.project),limit},signal);
  signal.throwIfAborted();
  const scope = simple ? "device_metadata" : "device_metadata_and_retained_text_including_tags_calendar";
  return content({workspace:{id:store.workspace,name:"Personal"},search_scope:query ? scope : undefined,
    meetings:page.items.map(row=>store.published.meeting(row.id)),next_offset:page.more ? offset+limit : undefined,
    next_cursor:finish(page.more)});
}

export function meetingTools(store:MeetingToolStore) {
  const {library} = store;
  return (name:string,args:Args)=>{
    if (name==="query_projects") return content(library.projects().map(({id,name})=>({id,name})));
    if (name==="get_meetings") return chatMeetings(store,args);
    const {id} = store.published.meeting(string(args.meeting_id));
    switch (name) {
      case "get_meeting_transcript": {
        const revision = string(args.revision);
        if (!store.feed.snapshot(id)?.sessions.some(row=>row.revision===revision)) throw new Error();
        return content(store.lines(id,revision,{ordinal:position(args.ordinal),offset:position(args.offset)}));
      }
      case "get_screenshot": {
        const shot=string(args.screenshot_id);
        if (!shot || !store.published.images({meeting:id,shot,limit:1,offset:0}).length) throw new Error();
        const bytes=store.imageBytes(id,shot);
        return {content:[{type:"image",mimeType:screenshotFormats[imageFormat(bytes)].mime,data:Buffer.from(bytes).toString("base64")}]};
      }
      default: throw new Error();
    }
  };
}

export class MeetingReadBudget {
  private remaining = 120_000;
  private calls = 0;

  begin() {
    if (++this.calls > 16 || !this.remaining) throw new Error("Meeting read limit reached");
  }

  accept(text:string) {
    if (text.length > this.remaining) throw new Error("Result too large");
    this.remaining -= text.length;
    return text;
  }
}

type SearchAccess = {policy?:AgentToolPolicy; worker?:boolean; current?:()=>boolean; budget?:MeetingReadBudget};

export function meetingSearch(store:MeetingSearchStore,signal:AbortSignal,{policy,worker,current,budget=new MeetingReadBudget()}:SearchAccess={}):ToolAccess {
  const definitions = searchTools.filter(tool => allowsMeetingTool(policy, tool.name, worker));
  if (!definitions.length) throw new Error("この Agent は会議検索を利用できません。");
  const call=meetingTools(store);
  function checkAccess() {
    signal.throwIfAborted();
    if (current && !current()) throw new Error("Meeting search permission changed");
  }
  function finish(result:ReturnType<typeof call>) {
    const item=result.content[0];
    if (!("text" in item)) throw new Error("Not a text result");
    return budget.accept(item.text);
  }
  return {definitions,execute(name,args) {
    checkAccess();
    budget.begin();
    if (!validCall(definitions,name,args)) throw new Error("Invalid tool or arguments");
    if (name!=="query_meetings") return finish(call(name,args));
    return queryMeetings(store,args,signal).then(result=>{
      checkAccess();
      return finish(result);
    });
  }};
}
