import type { AssistantProvider, ModelChoice } from "../contract/provider";
import type { Task } from "../contract/tasks";
import type { Store } from "../storage/store";
import type { ReviewFile, ReviewReport } from "../storage/review-document";
import { reviewChanges, reviewInstructions } from "./review-changes";

type RollingReviewStore = Pick<Store,"assistant"|"tasks">;

function localDay(time:number) {
  const date = new Date(time);
  return [date.getFullYear(),String(date.getMonth()+1).padStart(2,"0"),String(date.getDate()).padStart(2,"0")].join("-");
}

function deliver(store:RollingReviewStore, task:Task, file:ReviewFile) {
  const pending = file.state.pending;
  if (!pending) return store.tasks.finish(task,{silent:true});
  const home = store.assistant.home(task.agent);
  if (pending.task !== task.id) {
    file = home.saveReview({...file,state:{...file.state,pending:{...pending,task:task.id}}});
  }
  const delivered = store.tasks.finish(task,{body:`## ${pending.title}\n\n${pending.body}`});
  if (delivered) {
    try { home.saveReview({...file,state:{...file.state,pending:undefined}}); }
    catch { console.warn("Review receipt cleanup deferred"); }
  }
  return delivered;
}

type Options = {
  store:RollingReviewStore; task:Task; provider:AssistantProvider; signal:AbortSignal; now:number;
  prepare:()=>Promise<ModelChoice & {system:string}>; validate:()=>boolean;
};

export async function runRollingReview({store,task,provider,signal,now,prepare,validate}:Options) {
  const {reviews} = store.tasks;
  const home = () => store.assistant.home(task.agent);
  let file = home().review();
  if (file.state.pending) {
    if (!reviews.delivered(task.agent,file.state.pending.task)) return deliver(store,task,file);
    file = home().saveReview({...file,state:{...file.state,pending:undefined}});
  }
  const scan = reviews.discover(file.state,now);
  let body = file.body;
  let report:ReviewReport | null = null;
  let page = scan.pages.next();
  if (!page.done || body.trim()) {
    const model = await prepare();
    const system = `${model.system}\n${reviewInstructions}`;
    const beforeSend=()=>{
      if (!validate()) throw new Error("実行条件が変わりました。再試行してください。");
      scan.validate();
      if (home().review().version !== file.version) throw new Error("ファイルが更新されました。読み直してください。");
    };
    do {
      signal.throwIfAborted();
      beforeSend();
      if (body.length > 64000) throw new Error("継続リストが長すぎます。完了分を別ファイルに移してください。");
      const meetings = page.value ?? [];
      const prompt = JSON.stringify({request:task.prompt,today:localDay(now),list:body,draftReport:report,
        meetings:meetings.map(meeting=>({...meeting,date:localDay(meeting.created)}))});
      const result = await provider.complete({...model,system,prompt,cwd:home().path,background:true,beforeSend},signal);
      signal.throwIfAborted();
      ({body,report} = reviewChanges(body,meetings,result));
      page = scan.pages.next();
    } while (!page.done);
  }
  if (!validate()) return false;
  scan.validate();
  const state = scan.next();
  if (report) state.pending = {...report,task:task.id};
  const saved = home().saveReview({body,state,version:file.version});
  return deliver(store,task,saved);
}
