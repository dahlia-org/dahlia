import { chatScheduleTriggers, isMeetingSignal, type Schedule, type ScheduleInput, type Trigger } from "../../contract/tasks";
import type { ScheduleReview } from "../../contract/tool-review";
import type { TaskStore } from "../../storage/tasks";
import { validateSchedule } from "../../storage/schedules";
import { index, position, string, text, tool, type Args } from "../tool-input";

const actions = ["list","create","update","pause","resume","delete"] as const;
export const scheduleTool = tool("schedule", `Manage this agent's recurring schedules, not a one-off task or calendar event. Only on an explicit user request. List first for an existing ID. Supply name, trigger, minutes and prompt on create; omit unchanged fields on update. New schedules run in the Bot home conversation using the Bot model. Migrated schedules keep their isolated scope on edit. For new Gmail or Slack messages use an event source in Bot settings. Never create a polling schedule for new messages. Use remind for one-time requests. Times are minutes after local midnight, intervals are 15–525600 minutes. For cron supply a five-field cron expression in cron and minutes=0. Use 0 for started, finished, meetingStarted, meetingEnded, meetingAfterTranscript or preparation. meetingStarted, meetingEnded and meetingAfterTranscript only create inbox signals without transcript. meetingAfterTranscript defers this agent's end signals for up to 24 hours when automatic transcription is enabled. Only started and finished run recording tasks automatically. rollingReview updates the ongoing checklist from meeting summaries on weekdays, weeklyReview reviews summaries on Mondays. No meeting context on ordinary timers. Changes follow this chat's approval mode and never unpause the agent.`, {
  action:{...text,enum:actions},schedule_id:text,name:{...text,maxLength:80},trigger:{...text,enum:chatScheduleTriggers},
  minutes:index,cron:{...text,maxLength:256},prompt:{...text,maxLength:32000},offset:index,
},["action"]);

type Proposal = {review:ScheduleReview; apply:()=>object};

function list(tasks:TaskStore, agent:string, offset:number):Proposal {
  const load = () => tasks.schedules(agent,offset,21);
  const page = load();
  const schedules:Schedule[] = [];
  let size = 0;
  for (const item of page) {
    size += item.prompt.length;
    if (size > 64000 || schedules.length === 20) break;
    schedules.push(item);
  }
  return {review:{kind:"schedules",schedules},apply:()=>{
    if (JSON.stringify(load().slice(0,schedules.length)) !== JSON.stringify(schedules)) throw new Error("Schedules changed");
    const shared = schedules.map(({id,name,trigger,minutes,cron,prompt,enabled,calendar})=>({id,name,trigger,minutes,cron,prompt,enabled,...(calendar ? {calendar:{...calendar,conditions:undefined}} : {})}));
    return {schedules:shared,next_offset:schedules.length < page.length ? offset+schedules.length : null};
  }};
}

function scheduleDraft(agent:string, args:Args, previous?:Schedule):ScheduleInput {
  const trigger = string(args.trigger ?? previous?.trigger) as Trigger;
  if (previous?.trigger === "calendar" && (args.trigger !== undefined || args.minutes !== undefined)) throw new Error("Edit calendar timing in the app");
  if (trigger === "calendar" ? previous?.trigger !== "calendar" : !chatScheduleTriggers.includes(trigger)) throw new Error("Invalid trigger");
  const minutes = position(args.minutes === undefined ? previous?.minutes : args.minutes);
  if ((args.trigger !== undefined && args.trigger !== previous?.trigger && args.minutes === undefined) ||
      ((isMeetingSignal(trigger) || ["started","finished","preparation"].includes(trigger)) && minutes !== 0)) throw new Error("Invalid time");
  const name = args.name === undefined ? previous?.name : string(args.name).trim();
  if (!previous && !name) throw new Error("Name required");
  const prompt = string(args.prompt === undefined ? previous?.prompt : args.prompt);
  if (trigger!=="cron" && args.cron!==undefined) throw new Error("Unexpected cron expression");
  const cron=trigger==="cron" ? string(args.cron ?? previous?.cron).trim() : undefined;
  const input = {agent,name,trigger,minutes,cron,prompt,...(trigger === "calendar" ? {calendar:previous?.calendar} : {})};
  validateSchedule(input,Date.now());
  return input;
}

export function prepareSchedule(tasks:TaskStore, agent:string, paused:boolean, args:Args):Proposal {
  const {action,schedule_id,offset,...fields} = args;
  if (action === "list" && schedule_id === undefined && !Object.keys(fields).length) return list(tasks,agent,position(offset));
  if (offset !== undefined || (action !== "create" && action !== "update" && action !== "pause" && action !== "resume" && action !== "delete")) {
    throw new Error("Invalid action");
  }
  const write = action === "create" || action === "update";
  if (!write && Object.keys(fields).length || action === "create" && schedule_id !== undefined ||
      Object.values(fields).some(value=>value == null)) throw new Error("Unexpected fields");
  const previous = action === "create" ? undefined : tasks.findSchedule(agent,string(schedule_id));
  if (previous && (action === "pause" && !previous.enabled || action === "resume" && previous.enabled)) throw new Error("Already set");
  const draft = write ? scheduleDraft(agent,fields,previous) : previous!;
  if (previous?.needsModel && action!=="delete") throw new Error("Choose the Bot model and save this automation in the app");
  const automatic=action!=="delete" && action!=="pause" && !isMeetingSignal(draft.trigger) ? tasks.models.automatic(agent) : undefined;
  return {review:{kind:"schedule",action,previous,draft,automatic},apply:()=>{
    if (automatic) tasks.models.verifyAutomatic(agent,automatic);
    if (previous) tasks.verifySchedule(agent,previous.id,previous);
    let id:string;
    if (write) id = tasks.schedule({...draft,id:previous?.id,expectedAutomatic:automatic && !automatic.model ? null : automatic});
    else {
      id = previous!.id;
      tasks.changeSchedule({agent,id,action});
      if (action === "delete") return {deleted:id};
    }
    const {enabled,due} = tasks.findSchedule(agent,id);
    return {schedule_id:id,enabled,next:due === null || !enabled || paused ? null : new Date(due).toISOString()};
  }};
}
