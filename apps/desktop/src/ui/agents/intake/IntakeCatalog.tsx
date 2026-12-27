import { useEffect, useState } from "react";
import { ArrowUpRight } from "lucide-react";
import type { Client } from "../../../contract/api";
import { intakeKind, type IntakeConnection } from "../../../contract/gateway";
import { sameModel } from "../../../contract/generation-models";
import type { Model, ModelChoice } from "../../../contract/provider";
import { ModelField } from "../../ModelField";
import { requestError, translate } from "../../language";
import { intensity } from "../../reasoning";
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

export function availableDestination(models:Model[] | undefined,destination?:ModelChoice) {
  const model=models?.find(item=>sameModel(item,destination));
  return !!model && (!destination?.thinking || !!model.levels?.includes(destination.thinking));
}

export function IntakeModel({models,value,choose,empty}:{models:Model[];value?:ModelChoice;choose:(item?:ModelChoice)=>void;empty?:string}) {
  const levels=models.find(item=>sameModel(item,value))?.levels ?? [];
  return <>
    <ModelField label={translate("モデル")} choices={models} value={value} empty={empty ?? translate("取り込み用モデルを選択")}
      onChange={item=>{if (!sameModel(item,value)) choose(item && {provider:item.provider,model:item.model});}}/>
    {value && (!!levels.length || value.thinking) && <label>{translate("推論強度")}<select value={value.thinking ?? ""}
      onChange={event=>choose({...value,thinking:levels.find(level=>level===event.target.value)})}>
      <option value="">{translate("自動")}</option>
      {value.thinking && !levels.includes(value.thinking) && <option disabled value={value.thinking}>{translate("利用不可")}</option>}
      {levels.map(level=><option key={level} value={level}>{translate(intensity[level])}</option>)}</select></label>}
  </>;
}
