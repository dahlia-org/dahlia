import type { OperationStatus, OperationSummary } from "../contract/chat-work";
import { guideTopics } from "./bundled-skills/catalog";

const modes=["async","wait","auto","steer","queue"];
const states=["pending","queued","running","completed","failed","cancelled","interrupted","waitingForUser","done","dismissed"];
const deliveries=["queued","steered","duplicate"];
const lists=["meetings","threads","messages","tasks","events","settings","applied","conflicts","items","lines","cancelled"];
const guideLimit=600;

export function operationInput(name:string,args:unknown) {
  if (!args || typeof args!=="object" || Array.isArray(args)) return;
  const {topic,mode,limit,meeting_ids,changes}=args as Record<string,unknown>;
  const fields:Record<string,string|number>={};
  if (name==="dahlia_guide" && typeof topic==="string" && Object.hasOwn(guideTopics,topic)) fields.topic=topic;
  if ((name==="delegate_task" || name==="thread_send") && typeof mode==="string" && modes.includes(mode)) fields.mode=mode;
  if (typeof limit==="number" && Number.isInteger(limit) && limit>=1 && limit<=100) fields.limit=limit;
  if (name==="get_meetings" && Array.isArray(meeting_ids)) fields.meetings=meeting_ids.length;
  if (name==="settings_set" && Array.isArray(changes)) fields.changes=changes.length;
  if (Object.keys(fields).length) return fields;
}

type Outcome=OperationSummary & {status:Exclude<OperationStatus,"running">};

export function operationOutcome(name:string,text:string):Outcome {
  if (name==="dahlia_guide") {
    if (!Object.values(guideTopics).includes(text)) return {status:"completed"};
    const excerpt=Array.from(text).slice(0,guideLimit).join("");
    return {status:"completed",excerpt,truncated:excerpt.length<text.length};
  }
  let result:unknown;
  try { result=JSON.parse(text); } catch { return {status:"failed"}; }
  if (!result || typeof result!=="object") return {status:"failed"};
  if (Array.isArray(result)) return {status:"completed",output:{items:result.length}};
  const data=result as Record<string,unknown>;
  if (data.success===false && data.approval==="declined") return {status:"declined"};
  if (data.success===false || data.isError===true || data.error || data.opened===false) return {status:"failed"};
  const fields:Record<string,string|number|boolean>={};
  if (name==="list_mcp_resources" && Array.isArray(data.resources)) fields.items=data.resources.length;
  if (name==="read_mcp_events" && Array.isArray(data.items)) {
    fields.events=data.items.filter(item=>item?.type==="event").length;
    if (data.items.some(item=>item?.type==="truncated")) fields.truncated=true;
    return {status:"completed",output:fields};
  }
  for (const key of lists) if (Array.isArray(data[key])) fields[key]=data[key].length;
  if (typeof data.status==="string" && states.includes(data.status)) fields.status=data.status;
  if (typeof data.delivery==="string" && deliveries.includes(data.delivery)) fields.delivery=data.delivery;
  if (data.truncated===true) fields.truncated=true;
  const failed=name==="settings_set" && fields.conflicts && !fields.applied;
  return {status:failed ? "failed" : "completed",output:Object.keys(fields).length ? fields : undefined};
}
