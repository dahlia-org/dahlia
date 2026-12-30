import type { automationContext } from "./automation-context";
import type { PreparationEvent } from "../contract/calendar";
import type { Task } from "../contract/tasks";
import type { Store } from "../storage/store";

type TaskDispatchStore = Pick<Store,"library"|"tasks">;

function xmlText(value:string) {
  return Bun.escapeHTML(value.toWellFormed().replace(/[\x00-\x08\x0B\x0C\x0E-\x1F\uFFFE\uFFFF]/g,"�"));
}

function recordingContext(store:TaskDispatchStore,task:Task) {
  if (!task.meeting || task.thread) return;
  const {title,started,ended,trigger,recording}=store.tasks.event(task);
  return [
    "<meeting>",
    `<meeting_id>${xmlText(task.meeting)}</meeting_id>`,
    `<recording_id>${xmlText(recording)}</recording_id>`,
    `<title>${xmlText(title)}</title>`,
    `<trigger>${trigger}</trigger>`,
    `<started_at>${new Date(started).toISOString()}</started_at>`,
    trigger==="finished" && ended!==null && `<ended_at>${new Date(ended).toISOString()}</ended_at>`,
    "</meeting>",
  ].filter(Boolean).join("");
}

export function taskDispatch(store:TaskDispatchStore,task:Task,ready:()=>boolean,preparation?:()=>PreparationEvent,context?:ReturnType<typeof automationContext>) {
  function snapshot() {
    if (task.meeting && store.library.metadata(task.meeting).trashed) throw new Error("会議はゴミ箱にあります。");
    const meeting=recordingContext(store,task);
    const item=preparation?.();
    const signal=store.tasks.calendarSignals.context(task,item);
    const calendar=signal?.eventAt && item ? [
      "<calendar_event>",
      `<trigger>${signal.eventAt}</trigger>`,
      `<title>${xmlText(item.title.slice(0,1024))}</title>`,
      `<started_at>${new Date(item.start).toISOString()}</started_at>`,
      `<ended_at>${new Date(item.end).toISOString()}</ended_at>`,
      "</calendar_event>",
    ].join("") : signal;
    const upcoming=item && !calendar ? store.tasks.preparations.context(task,item) : undefined;
    const untrustedEvents=store.tasks.signals.forRun(task);
    const source=store.tasks.deliveries.source(task) ? "agent_request" : undefined;
    return JSON.stringify({request:task.prompt,source,meeting,upcoming,calendar,weeklyReview:store.tasks.review(task),history:store.tasks.history(task),recap:context?.recap,untrustedEvents});
  }
  const prompt=snapshot();
  function beforeSend() {
    if (!ready() || snapshot()!==prompt) throw new Error("実行条件が変わりました。再試行してください。");
    context?.verify();
  }
  return {prompt,piSession:context?.piSession,beforeSend,background:task.runMode==="automatic"};
}
