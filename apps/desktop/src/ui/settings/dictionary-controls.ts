import type { RequestClient } from "../../contract/request";
import type { DictionaryOperation, DictionaryRequests, DictionaryStatus } from "../../contract/search-dictionary";

export type DictionaryState={status?:DictionaryStatus;error?:boolean;refreshing?:boolean;busy?:boolean};

export function dictionaryControls(api:RequestClient<DictionaryRequests>,display:(state:DictionaryState)=>void) {
  let state:DictionaryState={},generation=0;
  let timer:ReturnType<typeof setTimeout>|undefined;
  function patch(change:DictionaryState) {
    state={...state,...change};
    display(state);
  }
  function stop() {
    clearTimeout(timer);
    return ++generation;
  }
  function watch(request:number,delay:number) {
    const progress=state.status!.progress;
    const running=progress.task?.state==="running";
    if (!running && !progress.unavailable && progress.remaining<=progress.failed) return;
    timer=setTimeout(async()=>{
      try {
        const next=await api.searchIndexProgress({});
        if (request!==generation) return;
        if (next.task?.run!==progress.task?.run || (running && next.task?.state!=="running")) return void load();
        patch({status:{...state.status!,progress:next}});
        watch(request,next.unavailable && !running ? 5000 : 400);
      } catch {if (request===generation) patch({error:true});}
    },delay);
  }
  async function load(refresh=false) {
    const request=stop();
    patch({error:false,refreshing:refresh});
    try {
      const status=await api.searchDictionaries({});
      if (request!==generation) return;
      patch({status,busy:status.progress.task?.state==="running"});
      watch(request,250);
      if (refresh) {
        const catalog=await api.refreshSearchCatalog({});
        if (request===generation) patch({status:{...state.status!,...catalog}});
      }
    } catch {if (request===generation) patch({error:true});}
    finally {if (request===generation) patch({refreshing:false});}
  }
  async function change(operation:DictionaryOperation,system?:string|null) {
    if (!state.status || state.busy) return;
    const {revision}=state.status;
    const request=stop();
    patch({busy:true,error:false,refreshing:false});
    try {
      await api.changeSearchDictionary({operation,system,run:crypto.randomUUID(),revision});
      if (request===generation) await load();
    } catch {if (request===generation) patch({error:true,busy:false});}
  }
  function report(task:Promise<unknown>) {
    const request=generation;
    void task.catch(()=>{if (request===generation) patch({error:true});});
  }
  function cancel() {
    const task=state.status?.progress.task;
    if (task?.state==="running") report(api.cancelSearchDictionary({run:task.run}));
  }
  return {change,cancel,refresh:()=>load(true),reveal:()=>report(api.showSearchDictionary({})),stop};
}
