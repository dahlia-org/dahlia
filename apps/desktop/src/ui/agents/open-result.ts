import type { Client } from "../../contract/api";
import { workerActive, type WorkerThread } from "../../contract/tasks";

export async function openResult(api:Pick<Client,"changeTask">, agent:string, thread:string, worker:WorkerThread, visit:(thread:string)=>void) {
  const {id,revision,seen,notice} = worker;
  if (!workerActive(worker) && !seen && notice !== "question" && notice !== "suggestion") {
    await api.changeTask({agent,id,revision,action:"seen"});
  }
  visit(thread);
}
