import { Bot, Info } from "lucide-react";
import type { ModelChoice } from "../../contract/provider";
import { useComposerPopover } from "../chat/useComposerPopover";
import { ChatModel } from "../chat/ChatModel";
import { translate } from "../language";
import type { Catalog } from "../model-catalog";
import { availableDestination } from "../reasoning";
import "./automation-model.css";

type Props={
  label:string; models:Catalog; value?:ModelChoice|null; empty:string;
  reset:string; help?:string; choose:(choice?:ModelChoice)=>void;
};

export function BotModel({label,models,value,empty,reset,help,choose}:Props) {
  return <div className="bot-model" role="group" aria-label={label}>
    <div className="model-label"><Bot aria-hidden/>{label}{help && <ModelHelp text={help}/>}</div>
    <ChatModel models={models} label={label} custom={value ?? undefined} placeholder={empty}
      disabled={false} align="start" resetLabel={reset} change={async choice=>{choose(choice ?? undefined);return true;}}/>
    {value && models.catalog && !availableDestination(models.catalog,value) && <small>{translate("利用不可")}</small>}
  </div>;
}

function ModelHelp({text}:{text:string}) {
  const {button,popup}=useComposerPopover();
  return <>
    <button type="button" className="quiet model-help" aria-label={translate("モデルについて")} aria-describedby={popup.id} {...button}><Info aria-hidden/></button>
    <div className="model-help-content" {...popup}>{text}</div>
  </>;
}
