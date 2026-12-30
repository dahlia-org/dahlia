import type { ReminderReview } from "../../contract/tool-review";
import { validateReminder, type Reminders } from "../../storage/reminders";
import { instant, string, text, tool, type Args } from "../tool-input";

export const reminderTool = tool("remind","Propose a single future follow-up for this agent, not a recurring schedule or calendar event. Use an ISO 8601 time with seconds and timezone, and a standalone note. This runs once in the Bot home conversation with its model when due. Use event sources for new mail or Slack messages. Confirm the time with the user if ambiguous.",
  {at:{...text,format:"date-time"},note:{...text,maxLength:500}});

type Proposal = {review:ReminderReview; apply:()=>object};

export function prepareReminder(reminders:Reminders, agent:string, args:Args):Proposal {
  const draft = validateReminder({at:instant(args.at),note:string(args.note)},Date.now());
  return {review:{kind:"reminders",action:"create",items:[draft]},apply:()=>({
    event_id:reminders.save({agent,...draft}),at:new Date(draft.at).toISOString(),
  })};
}
