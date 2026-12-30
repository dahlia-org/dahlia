import type { RelatedTask, Task, Trigger } from "./tasks";
import type { Request } from "./request";
import type { InboxSignal } from "./inbox-items";

export const eventGroups={
  meetings:["started","finished","preparation","beforeMeeting","calendarStart","calendarEnd","calendarInvitation","dailyAgenda","weeklyAgenda"],
  schedules:["timer","weeklyReview","rollingReview","run","reminder"],
  incoming:["mail","slack","external"],
  replies:["reply"],
} as const;

export type EventFilter="all" | keyof typeof eventGroups;
export type AgentEventKind=typeof eventGroups[keyof typeof eventGroups][number];
export type AgentEvent=Pick<Task,"waiting"|"hold"|"waitingForRecording"|"calendarRetryAt"> & {
  id:string; received:number; kind:AgentEventKind; title:string|null; handled?:number|null; pendingSignal?:boolean;
  transcriptDeadline?:number|null; mailService?:string|null;
  runMode:Task["runMode"]|null; status:Task["status"]|null; notice:Task["notice"]|null;
};
export type EventQuery={agent:string; filter?:EventFilter; before?:string};
export type EventPage={events:AgentEvent[]; next?:string};
export type AgentEventRequests={
  agentEvents:Request<EventQuery,EventPage>;
  agentSignal:Request<{agent:string;id:string},{event:InboxSignal;related?:RelatedTask[]}>;
  closeAgentSignal:Request<{agent:string;event:InboxSignal}>;
};

export function scheduledEvent(trigger:Trigger):AgentEventKind {
  switch (trigger) {
    case "started": case "finished": case "preparation": case "weeklyReview": case "rollingReview": return trigger;
    default: return "timer";
  }
}
