import type { AutomationRoute } from "../../contract/automation";
import { translate } from "../language";
import { defaultRoute, placeKey, placeLabel, type BotThreads } from "./automation-route";

type Props = {
  route?:AutomationRoute; threads?:BotThreads; legacy:boolean;
  change:(route?:AutomationRoute)=>void;
};

export function RouteFields({route,threads,legacy,change}:Props) {
  if (!route) return <div className="automation-route">
    <small>{translate("従来の動作です。MEMORY.md と会話の履歴は送りません。")}</small>
    <button type="button" onClick={()=>change(defaultRoute)}>{translate("実行先を設定")}</button>
  </div>;
  const places:AutomationRoute["runsIn"][] = ["new","home",...(threads ?? []).map(item=>({thread:item.id}))];
  const value=placeKey(route.runsIn);
  if (!places.some(place=>placeKey(place)===value)) places.push(route.runsIn);
  return <div className="automation-route">
    <label>{translate("実行先")}<select value={value} onChange={event=>change({runsIn:places[event.target.selectedIndex]!})}>
      {places.map(place=><option key={placeKey(place)} value={placeKey(place)}>{placeLabel(place,threads)}</option>)}
    </select></label>
    {legacy && <button type="button" className="quiet" onClick={()=>change(undefined)}>{translate("従来の動作に戻す")}</button>}
  </div>;
}
