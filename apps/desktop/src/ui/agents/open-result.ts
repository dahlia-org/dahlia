import type { Client } from "../../contract/api";
import { workerActive, type WorkerThread } from "../../contract/tasks";

function unreadReport(worker:WorkerThread) {
  return !workerActive(worker) && !worker.seen && worker.notice!=="question" && worker.notice!=="suggestion";
}

export function observeReport(api:Pick<Client,"changeTask">,agent:string,worker:WorkerThread,fail:(message:string)=>void) {
  if (!unreadReport(worker)) return;
  const {id,revision}=worker;
  let current=true;
  function markRead() {
    if (document.hidden) return;
    document.removeEventListener("visibilitychange",markRead);
    void api.changeTask({agent,id,revision,action:"seen"}).catch(reason=>{if (current) fail(String(reason));});
  }
  document.addEventListener("visibilitychange",markRead);
  markRead();
  return ()=>{current=false;document.removeEventListener("visibilitychange",markRead);};
}

export async function openResult(api:Pick<Client,"changeTask">, agent:string, thread:string, worker:WorkerThread, visit:(thread:string)=>void) {
  const {id,revision} = worker;
  if (unreadReport(worker)) {
    await api.changeTask({agent,id,revision,action:"seen"});
  }
  visit(thread);
}
