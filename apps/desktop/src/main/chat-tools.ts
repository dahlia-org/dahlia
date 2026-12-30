import type { Agent, AssistantRequests, ChatTarget } from "../contract/assistant";
import { chatToolPolicy, allowsAgentTool, allowsMeetingTool } from "../contract/agent-tools";
import type { Model, ModelChoice, ProviderRuntime, ToolAccess } from "../contract/provider";
import type { WorkspaceChange } from "../contract/workspace";
import type { Store } from "../storage/store";
import { agentActions } from "./agent-actions/tools";
import { workerRouting } from "./agent-actions/routing";
import { calendarTools, type CalendarSourceFactory } from "./calendar-actions/tools";
import { chatCanvas, readCanvasTool, writeCanvasTool } from "./canvas-tools";
import { guideTool } from "./guide-tool";
import { chatMcp } from "./chat-mcp";
import type { MeetingReadBudget } from "./meeting-tools";
import { projectOrganization } from "./project-organization";
import { delegationTools } from "./delegation-tools";
import type { Delegations } from "./delegations";
import { settingsTools, type SettingServices } from "./settings-actions/tools";
import type { ToolReviews } from "./tool-reviews";
import { threadTools } from "./thread-actions/tools";
import type { ThreadDispatch } from "./thread-actions/dispatch";
import type { WorkerWaits } from "./worker-waits";
import type { WorkerChannel } from "./worker-steering";
import type { ChatFileSession } from "./chat-file-access";
import { chatFileTools } from "./chat-file-tools";
import type { WebSessionFactory } from "./web-access";
import { webTools } from "./web-tools";

type ChatToolsStore = Pick<Store,"assistant"|"preferences"|"tasks"|"threadRuns"|"delegations"|"published"|"workspace"|"feed"|"documents"|"library">;

type Context = {
  budget:MeetingReadBudget;
  followTranscript?:true;
  calendarRoute?:{host:string;service:string};
  files?: ChatFileSession;
  web?: WebSessionFactory;
  store:ChatToolsStore; agent?:Agent; thread:string; defaults:Model; signal:AbortSignal; runtime:Pick<ProviderRuntime,"models">;
  reviews:ToolReviews; waits:WorkerWaits; attempt:string; search?:ToolAccess; organizing?:boolean; changed:(change:WorkspaceChange)=>void;
  stopped?:(id:string)=>void; settings?:SettingServices; workerChannel?:WorkerChannel; createCanvas?:boolean; includeCanvas?:boolean;
  target:ChatTarget; selected:ModelChoice; delegations:Delegations; calendar?:ReturnType<CalendarSourceFactory>; beforeSend?:()=>void;
  dispatch:ThreadDispatch; waiting:()=>string[]; updateThread:(input:AssistantRequests["updateThread"]["params"])=>void;
};

export function combineTools(signal:AbortSignal, beforeTool:()=>void, ...groups:(ToolAccess | undefined)[]):ToolAccess | undefined {
  const routes = new Map<string,ToolAccess>();
  const definitions = groups.flatMap(group=>{
    if (!group) return [];
    for (const item of group.definitions) {
      if (routes.has(item.name)) throw new Error("Duplicate chat tool");
      routes.set(item.name,group);
    }
    return group.definitions;
  });
  if (!definitions.length) return;
  return {definitions,execute(name,args) {
    signal.throwIfAborted();
    const group = routes.get(name);
    if (!group) throw new Error("Tool unavailable");
    beforeTool();
    return group.execute(name,args);
  }};
}

function canvasAccess({store,target,signal,agent,thread,search,beforeSend,changed,createCanvas,includeCanvas}:Context) {
  const meeting=target.scope===undefined ? target.id : undefined;
  const policy=chatToolPolicy(agent);
  if (!beforeSend || (!meeting && !(search && includeCanvas)) || !allowsMeetingTool(policy,readCanvasTool.name)) return;
  return chatCanvas(store,{
    origin:"Chat",changed:id=>changed({kind:"canvas",id}),
    check(id) {
      signal.throwIfAborted();
      beforeSend();
      if (meeting && meeting!==id || agent && (store.assistant.agent(agent.id).revision!==agent.revision ||
        !store.assistant.directConversation(agent.id,thread))) throw new Error("Canvas unavailable");
      store.published.requireVisibleMeeting(id);
    },
  },{meeting,createOnly:createCanvas,readOnly:!allowsMeetingTool(policy,writeCanvasTool.name)});
}

export async function chatTools(context:Context) {
  const {store,agent,thread,signal,settings,changed,search} = context;
  if (context.organizing) {
    if (agent || context.target.scope!=="personal" || !context.beforeSend) throw new Error("Invalid project review");
    return projectOrganization({...context,beforeSend:context.beforeSend});
  }
  const direct = !agent || store.assistant.directConversation(agent.id,thread);
  const beforeTool=()=>store.assistant.restarts.disarm({thread,attempt:context.attempt});
  const canvas=direct ? canvasAccess(context) : undefined;
  if (context.createCanvas) {
    if (!canvas || context.target.scope!==undefined) throw new Error("Canvas unavailable");
    return {...canvas,tools:combineTools(signal,beforeTool,canvas.tools)};
  }
  const policy=chatToolPolicy(agent);
  const guide = direct && allowsAgentTool(policy,"dahlia_guide") ? guideTool : undefined;
  const routing = agent && direct ? await workerRouting(agent,context.selected.provider,context.runtime,store.preferences.read().modelVisibility) : undefined;
  signal.throwIfAborted();
  const actions = agent && direct ? agentActions({...context,agent,routing,defaults:store.tasks.models.manual()}) : undefined;
  const helpers=direct && context.beforeSend ? delegationTools({...context,beforeSend:context.beforeSend}) : undefined;
  const threads=!agent && context.beforeSend ? threadTools({...context,beforeSend:context.beforeSend}) : undefined;
  const web = direct && context.beforeSend ? await context.web?.(signal) : undefined;
  signal.throwIfAborted();
  const validate = () => {
    signal.throwIfAborted();
    context.beforeSend!();
    if (agent) {
      if (!store.assistant.directConversation(agent.id,thread) || store.assistant.agent(agent.id).revision !== agent.revision) throw new Error("Conversation changed");
    } else store.assistant.directory.requireCaller(thread,context.attempt);
  };
  const internet = web && webTools({session:web,policy,reviews:context.reviews,validate});
  const mcp = direct && context.beforeSend ? chatMcp({feed:store.feed,budget:context.budget,signal,validate,
    meeting:context.followTranscript && context.target.scope === undefined ? context.target.id : undefined,
    search:!!search,agent:!!agent,policy}) : undefined;
  const files = !agent && context.target.scope !== "agent" && context.files && context.beforeSend ? chatFileTools({
    session: context.files, signal, reviews: context.reviews, validate,
  }) : undefined;
  const preferences = direct && settings ? settingsTools({...context,services:settings,savedAgent:id=>changed({kind:"agents",id})}) : undefined;
  const calendar = direct && context.calendar && context.beforeSend
    ? calendarTools({...context,beforeSend:context.beforeSend},context.calendar) : undefined;
  return {
    tools:combineTools(signal,beforeTool,actions?.tools,search,canvas?.tools,preferences?.tools,calendar?.tools,helpers?.tools,threads?.tools,files?.tools,internet?.tools,guide,mcp?.tools),
    instructions:[actions?.instructions,canvas?.instructions,calendar?.instructions,helpers?.instructions,threads?.instructions,files?.instructions,internet?.instructions,mcp?.instructions].filter(Boolean).join("\n"),
    used:()=>!!(actions?.used() || canvas?.used() || preferences?.used() || calendar?.used() || helpers?.used() || threads?.used() || files?.used() || internet?.used()),
  };
}
