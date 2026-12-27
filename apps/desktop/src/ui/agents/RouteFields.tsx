import type { AutomationRoute } from "../../contract/automation";
import { translate } from "../language";
import { parsePlace, placeKey, placeLabel, type BotThreads } from "./automation-route";

type Props = {
  route?:AutomationRoute; fallback:AutomationRoute; threads?:BotThreads; legacy:boolean; intake?:boolean;
  change:(route?:AutomationRoute)=>void;
};

function Places({label,value,places,threads,change}:{label:string; value:string; places:string[]; threads?:BotThreads; change:(key:string)=>void}) {
  const keys = [...places,...(threads ?? []).map(item=>`thread:${item.id}`)];
  if (!keys.includes(value)) keys.push(value);
  return <label>{label}<select value={value} onChange={event=>change(event.target.value)}>
    {keys.map(key=><option key={key} value={key}>{placeLabel(parsePlace(key),threads)}</option>)}
  </select></label>;
}

export function RouteFields({route,fallback,threads,legacy,intake,change}:Props) {
  return <fieldset className="automation-route">
    <legend>{translate("実行先と結果の送り先")}</legend>
    {route ? <>
      <div className="agent-identity">
        <Places label={translate("実行先")} value={placeKey(route.runsIn)} places={["new","home"]} threads={threads}
          change={key=>change({...route,runsIn:parsePlace(key) as AutomationRoute["runsIn"]})}/>
        <Places label={translate("結果の送り先")} value={placeKey(route.resultsTo)} places={intake ? ["inbox","home","none"] : ["task","inbox","home","none"]}
          threads={threads} change={key=>change({...route,resultsTo:parsePlace(key) as AutomationRoute["resultsTo"]})}/>
      </div>
      <small>{translate("実行先は、読み込む会話の履歴だけを決めます。結果を会話に送ると、ユーザーの発言なしで Bot のお知らせとして書き込みます。")}</small>
      {legacy && <button type="button" className="quiet" onClick={()=>change(undefined)}>{translate("従来の動作に戻す")}</button>}
    </> : <>
      <small>{translate("従来の動作です。MEMORY.md と会話の履歴は送りません。")}</small>
      <button type="button" onClick={()=>change(fallback)}>{translate("実行先と結果の送り先を設定")}</button>
    </>}
  </fieldset>;
}
