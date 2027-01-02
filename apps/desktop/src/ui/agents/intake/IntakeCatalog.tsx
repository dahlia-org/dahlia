import { createSignal, createEffect } from "solid-js";
import { ArrowUpRight } from "@lucide/solid";
import type { AutomationAPI } from "../automation-api";
import { intakeConnections, type Catalog } from "./intake-selection";
import { requestError, translate } from "../../language-core";
import { requestSetting } from "../../setting-request";

export function createIntakeCatalog(api:AutomationAPI,agent:string,mode:()=>"all"|"connections"|"offline") {
  const [catalog,receive]=createSignal<Catalog>();
  const [attempt,retry]=createSignal(0);
  const [failure,fail]=createSignal("");
  createEffect(()=>[attempt(),mode()] as const,([,access])=>{
    let cancelled=false;
    fail("");
    receive(undefined);
    if (access==="offline") return;
    void Promise.all([api.intakeConnections({agent}),access==="all" ? api.models({piOnly:true}) : []]).then(([{connections:sources,partial},models])=>{
      if (cancelled) return;
      const connections=intakeConnections(sources);
      receive({connections,models,partial});
    },reason=>{if (!cancelled) fail(requestError(reason));});
    return ()=>{cancelled=true;};
  });
  return {catalog,failure,retry:()=>retry(value=>value+1)};
}

export function IntakeSetup(props:{message:string;retry:()=>void;changes:EventTarget}) {
  return <div class="intake-setup">
    <p role="status">{props.message}</p>
    <div class="actions"><button type="button" onClick={props.retry}>{translate("再試行")}</button>
      <button type="button" onClick={event=>void requestSetting(props.changes,{page:"connectors"},event.currentTarget)}>
        {translate("コネクタを開く")}<ArrowUpRight/>
      </button>
    </div>
  </div>;
}
