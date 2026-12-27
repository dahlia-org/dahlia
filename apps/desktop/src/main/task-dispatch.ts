import type { automationContext } from "./automation-context";
import type { PreparationEvent } from "../contract/calendar";
import type { Task } from "../contract/tasks";
import type { Store } from "../storage/store";

type TaskDispatchStore = Pick<Store,"documents"|"library"|"tasks">;

function recordingContext(store:TaskDispatchStore,task:Task) {
  if (!task.meeting || task.thread) return;
  const {title,started,ended,trigger,recording}=store.tasks.event(task);
  const transcript=trigger==="finished" ? store.documents.transcript(task.meeting,recording)
    .map(({source,startMs,endMs,text})=>({source,startMs,endMs,text})) : undefined;
  return {title,started,trigger,ended:trigger==="finished" ? ended : undefined,transcript};
}

export function taskDispatch(store:TaskDispatchStore,task:Task,ready:()=>boolean,preparation?:()=>PreparationEvent,context?:ReturnType<typeof automationContext>) {
  function snapshot() {
    if (task.meeting && store.library.metadata(task.meeting).trashed) throw new Error("会議はゴミ箱にあります。");
    const meeting=recordingContext(store,task);
    const item=preparation?.();
    const calendar=store.tasks.calendarSignals.context(task,item);
    const upcoming=item && !calendar ? store.tasks.preparations.context(task,item) : undefined;
    const untrustedEvents=store.tasks.signals.forRun(task);
    const source=store.tasks.deliveries.source(task) ? "agent_request" : undefined;
    return JSON.stringify({request:task.prompt,source,meeting,upcoming,calendar,weeklyReview:store.tasks.review(task),history:store.tasks.history(task),untrustedConversation:context?.conversation,untrustedEvents});
  }
  const prompt=snapshot();
  function beforeSend() {
    context?.verify();
    if (!ready() || snapshot()!==prompt) throw new Error("実行条件が変わりました。再試行してください。");
  }
  return {prompt,beforeSend,background:task.runMode==="automatic"};
}
