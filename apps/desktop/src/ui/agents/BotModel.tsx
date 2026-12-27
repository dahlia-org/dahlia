import { RotateCcw } from "lucide-react";
import type { ModelChoice } from "../../contract/provider";
import { ChatModel } from "../chat/ChatModel";
import { translate } from "../language";
import type { Catalog } from "../model-catalog";
import { availableDestination } from "../reasoning";
import "./automation-model.css";

type Props={
  label:string; models:Catalog; value?:ModelChoice|null; empty:string;
  fallback?:ModelChoice|null; reset?:string; choose:(choice?:ModelChoice)=>void;
};

export function BotModel({label,models,value,empty,fallback,reset,choose}:Props) {
  return <div className="bot-model" role="group" aria-label={label}>
    <span>{label}</span>
    <ChatModel models={models} label={label} current={fallback ?? undefined} custom={value ?? undefined} placeholder={empty}
      allowReset={fallback!==undefined} disabled={false} align="start" change={async choice=>{choose(choice ?? undefined);return true;}}/>
    {value && models.catalog && !availableDestination(models.catalog,value) && <small>{translate("利用不可")}</small>}
    {reset && value && <button type="button" className="quiet automation-reset" onClick={()=>choose()}><RotateCcw/>{reset}</button>}
  </div>;
}
