import { eventTools, resourceTools, validateMcpCall } from "../contract/mcp-chat";
import { allowsMeetingTool, type AgentToolPolicy } from "../contract/agent-tools";
import type { ToolAccess } from "../contract/provider";
import type { TranscriptFeed } from "../storage/transcript-feed";
import { mcpSkills } from "./mcp-skills";
import type { MeetingReadBudget } from "./meeting-tools";
import { pause } from "./transcript-access";
import { event, eventMeeting, TranscriptReplay, validEventCursor } from "./transcript-replay";

type Access = {
  feed:TranscriptFeed; budget:MeetingReadBudget; signal:AbortSignal; validate:()=>void;
  meeting?:string; search:boolean; agent:boolean; policy?:AgentToolPolicy;
};
type Subscription = {replay:TranscriptReplay; stop:AbortController; reading:boolean};
const server = "dahlia";
const resources = mcpSkills(false);
const events = eventTools(server);

export function chatMcp({feed,budget,signal,validate,meeting,search,agent,policy}:Access) {
  const follow = !!(meeting || search) && allowsMeetingTool(policy,"get_meeting_transcript") &&
    events.every(item => allowsMeetingTool(policy,item.name));
  const definitions = [...(agent ? [] : resourceTools(server)), ...(follow ? events : [])];
  if (!definitions.length) return;
  const subscriptions = new Map<string,Subscription>();
  signal.addEventListener("abort", () => {
    for (const entry of subscriptions.values()) entry.stop.abort();
    subscriptions.clear();
  }, {once:true});

  function subscribe(name:string, args:unknown, cursor:string|null) {
    const id = eventMeeting(args);
    if (!id || meeting && meeting !== id || name !== event.name || !validEventCursor(cursor) ||
        subscriptions.size >= 4 || !feed.snapshot(id)) throw new Error("Unavailable subscription");
    const subscription_id = crypto.randomUUID();
    subscriptions.set(subscription_id,{replay:new TranscriptReplay(feed,id,cursor),stop:new AbortController(),reading:false});
    return JSON.stringify({subscription_id});
  }

  async function read(id:string, limit = 50, seconds = 25) {
    const entry = subscriptions.get(id);
    if (!entry || entry.reading) throw new Error("Subscription unavailable or already being read");
    const cursor = entry.replay.cursor;
    function end(reason:string) {
      subscriptions.delete(id);
      return JSON.stringify({items:[{type:"ended",reason}],more:false,cursor});
    }
    try { budget.begin(); }
    catch { return end("Meeting read limit reached. Resume in a new turn."); }
    entry.reading = true;
    const deadline = performance.now() + seconds * 1000;
    try {
      for (;;) {
        entry.stop.signal.throwIfAborted();
        validate();
        const page = entry.replay.next(limit,{countTruncation:true});
        if (!page) return end("Meeting unavailable");
        const items = [...(page.active?.truncated ? [{type:"truncated"}] : []), ...page.events.map(item => ({type:"event", ...item}))];
        if (items.length || performance.now() >= deadline) {
          const text = JSON.stringify({items,more:page.more,...(!page.more && {cursor:entry.replay.cursor})});
          try { return budget.accept(text); }
          catch { return end("Read limit reached. Resume with a smaller page or in a new turn."); }
        }
        await pause(entry.stop.signal);
      }
    } finally { entry.reading = false; }
  }

  const tools:ToolAccess = {definitions, execute(name,input) {
    signal.throwIfAborted();
    validate();
    const definition = definitions.find(item => item.name === name);
    if (!definition) throw new Error("MCP tool unavailable");
    validateMcpCall(definition,server,input);
    switch (name) {
      case "list_mcp_resources": if (input.cursor === undefined) return JSON.stringify({resources:resources.resources}); break;
      case "read_mcp_resource": {
        const file = resources.read(input.uri);
        if (file) return JSON.stringify({contents:[file]});
        break;
      }
      case "list_mcp_events": if (input.cursor === undefined) return JSON.stringify({events:[event]}); break;
      case "subscribe_mcp_events": return subscribe(input.name!,input.arguments,input.cursor ?? null);
      case "read_mcp_events": return read(input.subscription_id!,input.limit,input.wait_seconds);
      case "unsubscribe_mcp_events": {
        const id = input.subscription_id!;
        subscriptions.get(id)?.stop.abort();
        return JSON.stringify({cancelled:subscriptions.delete(id)});
      }
    }
    throw new Error("Unknown resource or cursor");
  }};
  const instructions = follow ? `Only follow saved speech when requested, using server dahlia, event ${event.name}. ${meeting ? `Use only meeting_id ${meeting}.` : "Confirm the meeting first."} Read in small pages. Unsubscribe before answering; no monitoring between turns.` : undefined;
  return {tools,instructions};
}
