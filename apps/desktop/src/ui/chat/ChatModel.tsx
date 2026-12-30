import { useContext, useEffect, useState } from "react";
import { ModelCatalog, type Catalog } from "../model-catalog";
import { ChevronDown } from "lucide-react";
import type { Client } from "../../contract/api";
import type { ModelChoice } from "../../contract/provider";
import { modelID, type ModelOption } from "../../contract/model-visibility";
import { sameModel } from "../../contract/generation-models";
import { modelDisplayName } from "../model-name";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { translate } from "../language";
import { destinationLabel, intensity } from "../reasoning";
import { useComposerPopover } from "./useComposerPopover";
import { ChatModelList } from "./ChatModelList";
import { ChatReasoning } from "./ChatReasoning";
import { chatModelChoice, reasoningSteps } from "./chat-model-options";
import "./chat-model.css";

type Props = {
  models:ReturnType<typeof useChatCatalog>; label:string; current?:ModelChoice; custom?:ModelChoice; disabled:boolean; align?:"start"|"end";
  change:(choice:ModelChoice|null)=>Promise<boolean>;
  busy?:boolean; resetLabel?:string; placeholder?:string; hint?:string;
};

export function useChatCatalog(api:Pick<Client,"models">,changes:EventTarget):Catalog {
  const shared=useContext(ModelCatalog);
  const [catalog,load] = useState<ModelOption[]>();
  const [revision,retry] = useState(0);
  const [error,fail] = useState("");
  useEffect(()=>{
    if (shared) return;
    const request=latestRequest();
    function refresh() {
      fail("");
      void request.run(()=>api.models({}),items=>{
        load(items);
        if (!items.length) fail(translate("「AI アカウント」で接続先を設定してください。"));
      },reason=>{load([]);fail(String(reason));});
    }
    refresh();
    const stop=observeWorkspace(changes,change=>{if (change.kind==="preferences") refresh();});
    return ()=>{stop();request.cancel();};
  },[api,changes,revision,shared]);
  return shared ?? {catalog,error,retry:()=>retry(value=>value+1)};
}

export function ChatModel(props:Props) {
  const {button,popup,close}=useComposerPopover(undefined,props.align ?? "end","auto");
  const [open,show]=useState(false);
  const {catalog,error,retry}=props.models;
  const choice=props.custom ?? props.current;
  const selected=catalog?.find(item=>sameModel(item,choice));
  const steps=reasoningSteps(selected);
  const name=selected ? modelDisplayName(selected) : choice?.model.startsWith("unity-") ?
    translate(catalog ? "利用不可" : "読み込み中…") : choice ? modelDisplayName(choice) : props.placeholder ?? translate("モデルを選択");
  const level=choice?.thinking ? translate(intensity[choice.thinking]) : steps.length ? translate("自動") : undefined;
  useEffect(()=>{
    if (props.disabled && open) popup.ref.current?.hidePopover();
  },[props.disabled,open,popup.ref]);

  async function choose(item:ModelOption|null) {
    if (props.disabled) return;
    if (!await props.change(item && chatModelChoice(item,choice))) return;
    const destination=item ?? catalog?.find(model=>sameModel(model,props.current));
    if (!reasoningSteps(destination).length) close();
  }

  return <>
    <button type="button" className="quiet chat-model" data-hint={props.hint} aria-description={props.hint} {...button} data-custom={!!props.custom} disabled={props.disabled || props.busy}
      data-max={choice?.thinking==="max"} aria-haspopup="dialog" aria-expanded={open}
      aria-label={choice ? translate("{0}：{1}",props.label,`${name} · ${destinationLabel(choice,catalog)}`) : name}>
      <bdi>{name}</bdi>{level && <span>{level}</span>}<ChevronDown aria-hidden/>
    </button>
    <div className="chat-model-popup" inert={props.busy} aria-busy={props.busy} {...popup} role="dialog" aria-label={props.label} onToggle={event=>{
      popup.onToggle(event);
      show(event.newState==="open");
    }}>
      {open && !props.disabled && <>
        <ChatModelList current={props.current} custom={props.custom} catalog={catalog} error={error} retry={retry} choose={choose}
          resetLabel={props.resetLabel}/>
        {choice && steps.length>0 && <ChatReasoning key={modelID(choice)} name={name} choice={choice} steps={steps} change={props.change}/>}
      </>}
    </div>
  </>;
}
