import type { TriggerCondition } from "../../contract/trigger-conditions";
import type { ScheduleDraft } from "../../contract/tasks";
import { translate } from "../language-core";
import { scheduleLabel } from "./schedule-options";

export const fieldNames={channel:"チャンネル",sender:"送信者",text:"本文",subject:"件名",body:"本文",title:"会議名",participant:"参加者"} as const;
export const operators={contains:"含む",equals:"等しい",excludes:"含まない",startsWith:"次で始まる"} as const;

function conditionLabel({field,operator,value}:TriggerCondition<keyof typeof fieldNames>) {
  return [translate(fieldNames[field]),translate(operators[operator]),JSON.stringify(value)].join(" ");
}

export function packageScheduleLabel(item:ScheduleDraft) {
  return [scheduleLabel(item),...(item.calendar?.conditions ?? []).map(conditionLabel)].join(" · ");
}
