import type { RequestClient } from "../../contract/request";
import { searchFields, type SearchWeights } from "../../contract/search";
import type { RankingOutcome, RankingRequests, RankingSample } from "../../contract/search-benchmark";

export type RankingState={
  sample?:RankingSample|null;
  phase:"loading"|"idle"|"running"|"clearing";
  outcome?:RankingOutcome|{status:"failed"};
};

export const weightKey=(weights:SearchWeights)=>searchFields.map(field=>weights[field]).join(",");

export function rankingControls(api:RequestClient<RankingRequests>,display:(state:RankingState)=>void) {
  let state:RankingState={phase:"loading"};
  let running:string|undefined;
  let generation=0;
  function patch(change:Partial<RankingState>) {
    state={...state,...change};
    display(state);
  }
  async function load() {
    const request=++generation;
    try {
      const sample=await api.rankingSample({});
      if (request===generation) patch({sample,phase:"idle"});
    } catch {if (request===generation) patch({phase:"idle",outcome:{status:"failed"}});}
  }
  function stop() {
    const run=running;
    running=undefined;
    if (run) void api.cancelRanking({run}).catch(()=>{});
  }
  function reset() {
    stop();
    patch({outcome:undefined,phase:state.phase==="running" ? "idle" : state.phase});
  }
  async function measure(reuse:boolean,weights:SearchWeights) {
    if (state.phase!=="idle") return;
    const run=crypto.randomUUID();
    running=run;
    patch({phase:"running",outcome:undefined});
    try {
      const outcome=await api.measureRanking({run,reuse,weights});
      if (running!==run) return;
      running=undefined;
      patch({phase:"idle",outcome,sample:outcome.status==="ready" ? outcome.sample : state.sample});
    } catch {
      if (running!==run) return;
      stop();
      patch({phase:"idle",outcome:{status:"failed"}});
    }
  }
  function cancel() {
    const run=running;
    if (run) void api.cancelRanking({run}).catch(()=>{
      if (running===run) patch({outcome:{status:"failed"}});
    });
  }
  async function clear() {
    if (state.phase!=="idle") return;
    const request=++generation;
    patch({phase:"clearing"});
    try {
      await api.forgetRankingSample({});
      if (request===generation) patch({phase:"idle",sample:null,outcome:undefined});
    } catch {if (request===generation) patch({phase:"idle",outcome:{status:"failed"}});}
  }
  return {load,measure,reset,cancel,clear,dispose(){generation++;stop();}};
}
