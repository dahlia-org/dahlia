import { useEffect, useState } from "react";
import { ArrowUpRight } from "lucide-react";
import type { Client } from "../../../contract/api";
import { intakeKind, isGmail, type IntakeConnection } from "../../../contract/gateway";
import { sameRegistration, type IntakeSource } from "../../../contract/intake";
import type { Model } from "../../../contract/provider";
import { requestError, translate } from "../../language";
import { requestSetting } from "../../setting-route";

type Catalog={partial:boolean;connections:IntakeConnection[]; models:Model[]};
const rank=(connection:IntakeConnection)=>({mail:0,slack:1,other:2})[intakeKind(connection.service) ?? "other"];

export function intakeTrigger(service:string) {
  const kind=intakeKind(service);
  if (kind!=="mail") return kind;
  return isGmail(service) ? "gmail" : "other";
}

export function intakeSelection(connections:IntakeConnection[],kind:ReturnType<typeof intakeTrigger>,previous?:IntakeSource["connection"],partial=false) {
  const choices=connections.filter(item=>intakeTrigger(item.service)===kind);
  const connection=previous ?? (!partial && choices.length===1 ? choices[0] : undefined);
  const selected=connection && choices.find(item=>sameRegistration(item,connection));
  const picker=choices.length>0 && (partial || choices.length>1 || kind==="other" || !selected);
  return {choices,connection,selected,picker,unverified:partial && !selected && (!!previous || !choices.length)};
}

export function useIntakeCatalog(api:Client,agent:string,mode:"all"|"connections"|"offline") {
  const [catalog,receive]=useState<Catalog>();
  const [attempt,retry]=useState(0);
  const [failure,fail]=useState("");
  useEffect(()=>{
    if (mode==="offline") return;
    let cancelled=false;
    fail("");
    receive(undefined);
    void Promise.all([api.intakeConnections({agent}),mode==="all" ? api.models({piOnly:true}) : []]).then(([{connections:sources,partial},models])=>{
      if (cancelled) return;
      const connections=sources.filter(item=>intakeKind(item.service)).sort((left,right)=>rank(left)-rank(right));
      receive({connections,models,partial});
    },reason=>{if (!cancelled) fail(requestError(reason));});
    return ()=>{cancelled=true;};
  },[agent,api,attempt,mode]);
  return {catalog,failure,retry:()=>retry(value=>value+1)};
}

export function IntakeSetup({message,retry,changes}:{message:string;retry:()=>void;changes:EventTarget}) {
  return <div className="intake-setup">
    <p role="status">{message}</p>
    <div className="actions"><button type="button" onClick={retry}>{translate("再試行")}</button>
      <button type="button" onClick={event=>void requestSetting(changes,{page:"connectors"},event.currentTarget)}>
        {translate("コネクタを開く")}<ArrowUpRight/>
      </button>
    </div>
  </div>;
}
