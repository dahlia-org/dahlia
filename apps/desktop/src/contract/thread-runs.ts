import type { ModelChoice } from "./provider";

export type ThreadOrigin="request"|"answer"|"notice";
export type ThreadRunState="queued"|"running"|"completed"|"cancelled"|"interrupted"|"failed";
export type ThreadDelivery="none"|"pending"|"received"|"relaying"|"notified"|"held";
export type ThreadRun={
  id:string; parent:string; destination:string; title:string; prompt:string; created:number; started:number|null;
  finished:number|null; status:ThreadRunState; delivery:ThreadDelivery; excerpt:string|null;
  truncated:boolean; model:ModelChoice;
};
export type ThreadRunPage={items:ThreadRun[];next?:string};
export const threadExcerpt=2000;
export function threadRunActive(run:Pick<ThreadRun,"status">) {
  return run.status==="queued" || run.status==="running";
}
