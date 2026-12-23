import { useEffect, useState } from "react";
import { ChevronDown } from "lucide-react";
import type { Client } from "../../contract/api";
import type { ModelChoice } from "../../contract/provider";
import type { ModelOption } from "../../contract/model-visibility";
import { sameModel } from "../../contract/generation-models";
import { modelDisplayName } from "../model-name";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { translate } from "../language";
import { intensity, modelLabel } from "../reasoning";
import { useComposerPopover } from "./useComposerPopover";
import { ChatModelList } from "./ChatModelList";
import { ChatReasoning } from "./ChatReasoning";
import { chatModelChoice, reasoningSteps } from "./chat-model-options";
import "./chat-model.css";

type Props = {
  api:Pick<Client,"models">; changes:EventTarget; current?:ModelChoice; custom?:ModelChoice; disabled:boolean;
  change:(choice:ModelChoice|null)=>Promise<boolean>;
};

function useChatCatalog({api,changes}:Props) {
  const [catalog,load] = useState<ModelOption[]>();
  const [revision,retry] = useState(0);
  const [error,fail] = useState("");
  useEffect(()=>{
    const request=latestRequest();
    function refresh() {
      fail("");
      load(undefined);
      void request.run(()=>api.models({}),items=>{
        if (items.length) load(items);
        else fail(translate("「プロバイダー」でログインするか、「モデル」で API キーを登録してください。"));
      },reason=>fail(String(reason)));
    }
    refresh();
    const stop=observeWorkspace(changes,change=>{if (change.kind==="preferences") refresh();});
    return ()=>{stop();request.cancel();};
  },[api,changes,revision]);
  return {catalog,error,retry:()=>retry(value=>value+1)};
}

export function ChatModel(props:Props) {
  const {button,popup,close}=useComposerPopover(undefined,"end");
  const [open,show]=useState(false);
  const [listing,list]=useState(false);
  const {catalog,error,retry}=useChatCatalog(props);
  const choice=props.custom ?? props.current;
  const selected=catalog?.find(item=>sameModel(item,choice));
  const steps=reasoningSteps(selected);
  const adjustable=choice && steps.includes(choice.thinking);
  const name=choice ? modelDisplayName(selected ?? choice) : translate("モデルを選択");
  const level=choice?.thinking ? translate(intensity[choice.thinking]) : steps.length ? translate("自動") : undefined;
  useEffect(()=>{
    if (props.disabled && open) popup.ref.current?.hidePopover();
  },[props.disabled,open,popup.ref]);

  function choose(item:ModelOption|null) {
    if (props.disabled) return;
    props.change(item && chatModelChoice(item,choice));
    const destination=item ?? catalog?.find(model=>sameModel(model,props.current));
    if (reasoningSteps(destination).length) list(false);
    else close();
  }

  return <>
    <button type="button" className="quiet chat-model" {...button} data-custom={!!props.custom} disabled={props.disabled}
      data-max={choice?.thinking==="max"} aria-haspopup="dialog" aria-expanded={open}
      aria-label={choice ? translate("この会話のモデル：{0}",`${name} · ${modelLabel(choice)}`) : name}>
      <bdi>{name}</bdi>{level && <span>{level}</span>}<ChevronDown aria-hidden/>
    </button>
    <div className="chat-model-popup" {...popup} role="dialog" aria-label={translate("この会話のモデル")} onToggle={event=>{
      popup.onToggle(event);
      show(event.newState==="open");
      list(false);
    }}>
      {open && !props.disabled && (adjustable && !listing ?
        <ChatReasoning name={name} choice={choice} steps={steps} showModels={()=>list(true)} change={props.change}/> :
        <ChatModelList current={props.current} custom={props.custom} catalog={catalog} error={error} retry={retry}
          back={adjustable ? ()=>list(false) : undefined} choose={choose}/>)}
    </div>
  </>;
}
