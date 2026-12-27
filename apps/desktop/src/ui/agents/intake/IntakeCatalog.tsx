import { useEffect, useState } from "react";
import { ArrowUpRight } from "lucide-react";
import type { Client } from "../../../contract/api";
import { intakeKind, type IntakeConnection } from "../../../contract/gateway";
import type { Model } from "../../../contract/provider";
import { requestError, translate } from "../../language";
import { requestSetting } from "../../setting-route";

type Catalog={connections:IntakeConnection[]; models:Model[]};
const rank=(connection:IntakeConnection)=>({mail:0,slack:1,other:2})[intakeKind(connection.service) ?? "other"];

export function useIntakeCatalog(api:Client,agent:string,mode:"all"|"connections"|"offline") {
  const [catalog,receive]=useState<Catalog>();
  const [attempt,retry]=useState(0);
  const [failure,fail]=useState("");
  useEffect(()=>{
    if (mode==="offline") return;
    let cancelled=false;
    fail("");
    receive(undefined);
    void Promise.all([api.intakeConnections({agent}),mode==="all" ? api.models({piOnly:true}) : []]).then(([sources,models])=>{
      if (cancelled) return;
      const connections=sources.filter(item=>intakeKind(item.service)).sort((left,right)=>rank(left)-rank(right));
      receive({connections,models});
    },reason=>{if (!cancelled) fail(requestError(reason));});
    return ()=>{cancelled=true;};
  },[agent,api,attempt,mode]);
  return {catalog,failure,retry:()=>retry(value=>value+1)};
}

export function IntakeSetup({message,retry,changes,close}:{message:string;retry:()=>void;changes:EventTarget;close?:()=>void}) {
  function configure() {
    close?.();
    requestAnimationFrame(()=>void requestSetting(changes,{page:"connectors"}));
  }
  return <div className="intake-setup">
    <p role="status">{message}</p>
    <div className="actions"><button type="button" onClick={retry}>{translate("再試行")}</button>
      {close && <button type="button" onClick={configure}>{translate("コネクタを開く")}<ArrowUpRight/></button>}</div>
  </div>;
}
