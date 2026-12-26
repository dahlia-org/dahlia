import type { Occurrence } from "../contract/calendar";
import type { InboxFilter } from "../contract/tasks";
import type { EventFilter } from "../contract/agent-events";
import type { ChatHit } from "../contract/assistant";
import { isDraftAddress } from "../contract/chat-draft";
import { chatKey } from "../contract/chat-queue";
import type { ChatLocation } from "../contract/chat-window";

export type SidebarTab = "meetings" | "projects" | "chat";
export type AgentPlace = {page: "ai"; agent?: string} & (
  | {section?: "chat"; thread?: string; position?:number}
  | {section: "inbox"; filter?: InboxFilter; before?: string}
  | {section:"events"; agent:string; filter?:EventFilter; before?:string}
  | {section: "schedules" | "views"; agent: string}
  | {section: "view"; agent: string; path:string}
);
export type ProjectPlace = {page:"projects"; id?:string; month?:number; day?:number; offset?:number; query?:string; sort?:"name" | "latest"; ascending?:boolean};
export type SchedulePlace = {page:"schedule"; day:number; occurrence?:Occurrence};
export type Place = {page:"home"} | {page:"workspace"} | SchedulePlace | AgentPlace | ProjectPlace | {page:"meeting";id?:string;occurrence?:Occurrence;project?:string;tab?:string;query?:string;recording?:string;shot?:string;thread?:string;position?:number};

export function inboxPlace(place:AgentPlace | undefined, agent?:string):AgentPlace {
  return {page:"ai",section:"inbox",agent,filter:place?.section==="inbox" ? place.filter : undefined};
}

export function chatPlace({thread,target,position}:Pick<ChatHit,"thread"|"target"|"position">):Place {
  if (!target.scope) return {page:"meeting",id:target.id,tab:"chat",thread,position};
  return {page:"ai",agent:target.scope==="agent" ? target.id : undefined,thread,position};
}

export function chatLocation(place:Place):ChatLocation|undefined {
  if (!("thread" in place) || place.thread===undefined) return;
  const {thread,position}=place;
  if (place.page==="meeting" && place.id && place.tab==="chat") return {id:place.id,thread,position};
  if (place.page==="ai") return {id:place.agent ?? "",scope:place.agent ? "agent" : "personal",thread,position};
}
export type Direction = "back" | "forward";
export type History = Record<Direction,Place[]>;

export async function restorableHistory(history:History,direction:Direction,current:Place,retained:(chat:ChatLocation)=>Promise<boolean>) {
  const stack=history[direction];
  let length=stack.length;
  while (length) {
    const candidate=stack[length-1];
    const chat=chatLocation(candidate);
    const agentHome=chat?.scope==="agent" && chat.thread==="";
    if (!samePlace(current,candidate) && (!chat || agentHome || !isDraftAddress(chat.thread) || await retained(chat))) break;
    length--;
  }
  return length===stack.length ? history : {...history,[direction]:stack.slice(0,length)};
}

export function resolveDraft(history:History,draft:ChatLocation,thread:string):History {
  const key=chatKey(draft);
  function replace(place:Place):Place {
    const chat=chatLocation(place);
    return chat && chatKey(chat)===key ? chatPlace({target:chat,thread}) : place;
  }
  return {back:history.back.map(replace),forward:history.forward.map(replace)};
}

export function withoutAgent(history: History, agent: string): History {
  const keep = (place: Place) => place.page !== "ai" || place.agent !== agent;
  return {back: history.back.filter(keep), forward: history.forward.filter(keep)};
}

function samePlace(current: Place, next: Place) {
  if (current.page !== next.page) return false;
  if (("position" in current ? current.position : undefined)!==("position" in next ? next.position : undefined)) return false;
  if (current.page === "meeting" && next.page === "meeting" &&
    (current.thread !== next.thread || current.shot !== next.shot || current.query !== next.query || current.recording !== next.recording)) return false;
  if (current.page === "ai" && next.page === "ai") {
    if (current.agent !== next.agent || (current.section ?? "chat") !== (next.section ?? "chat")) return false;
    if (current.section === "view" && next.section === "view") return current.path === next.path;
    if ((current.section === "inbox" && next.section === "inbox") || (current.section === "events" && next.section === "events")) {
      return (current.filter ?? "all") === (next.filter ?? "all") && current.before === next.before;
    }
    return ("thread" in current ? current.thread : undefined) === ("thread" in next ? next.thread : undefined);
  }
  return !("id" in current || "id" in next) || ("id" in current ? current.id : undefined) === ("id" in next ? next.id : undefined);
}

export function remember(history:History,current:Place,next:Place,direction?:Direction):History {
  if (!direction && samePlace(current, next)) return history;
  const push = (stack:Place[])=>current.page==="meeting" && !current.id ? stack : [...stack.slice(-49),current];
  if (direction==="back") return {back:history.back.slice(0,-1),forward:push(history.forward)};
  return {back:push(history.back),forward:direction ? history.forward.slice(0,-1) : []};
}
