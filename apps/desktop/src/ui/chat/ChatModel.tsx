import { useEffect, useState } from "react";
import { Check } from "lucide-react";
import type { Client } from "../../contract/api";
import { HarnessIcon } from "../HarnessTabs";
import { harnessName, type ModelChoice } from "../../contract/provider";
import type { ModelOption } from "../../contract/model-visibility";
import { sameModel } from "../../contract/generation-models";
import { modelDisplayName } from "../model-name";
import { latestRequest, observeWorkspace } from "../workspace-changes";
import { requestError, translate } from "../language";
import { intensity, modelLabel } from "../reasoning";
import { useComposerPopover } from "./useComposerPopover";
import { ChatModelList } from "./ChatModelList";
import { chatModelChoice, reasoningSteps } from "./chat-model-options";
import "./chat-model.css";

type Props = {
  api:Pick<Client,"models">; changes:EventTarget; label:string; current?:ModelChoice; custom?:ModelChoice; disabled:boolean; align?:"start"|"end";
  change:(choice:ModelChoice|null)=>Promise<boolean>;
  setDefault?:(choice:ModelChoice|null,previous?:ModelChoice)=>Promise<void>;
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
        else fail(translate("「プロバイダー」で接続先を設定してください。"));
      },reason=>fail(String(reason)));
    }
    refresh();
    const stop=observeWorkspace(changes,change=>{if (change.kind==="preferences") refresh();});
    return ()=>{stop();request.cancel();};
  },[api,changes,revision]);
  return {catalog,error,retry:()=>retry(value=>value+1)};
}

export function ChatModel(props:Props) {
  const {button,popup,close}=useComposerPopover(undefined,props.align ?? "end");
  const [open,show]=useState(false);
  const [saving,setSaving]=useState(false);
  const [failure,fail]=useState("");
  const {catalog,error,retry}=useChatCatalog(props);
  const {setDefault}=props;
  const choice=props.custom ?? props.current;
  const selected=catalog?.find(item=>sameModel(item,choice));
  const steps=reasoningSteps(selected);
  const name=choice ? modelDisplayName(selected ?? choice) : translate("モデルを選択");
  const level=choice?.thinking ? translate(intensity[choice.thinking]) : steps.length ? translate("自動") : undefined;
  useEffect(()=>{
    if (props.disabled && open) popup.ref.current?.hidePopover();
  },[props.disabled,open,popup.ref]);

  async function changeDefault(setDefault:NonNullable<Props["setDefault"]>) {
    setSaving(true);
    fail("");
    try {
      await setDefault(props.custom ?? null,props.current);
      if (props.custom) await props.change(null);
      close();
    } catch (error) { fail(requestError(error)); }
    finally { setSaving(false); }
  }

  function choose(item:ModelOption|null) {
    if (props.disabled) return;
    props.change(item && chatModelChoice(item,choice));
    const destination=item ?? catalog?.find(model=>sameModel(model,props.current));
    if (!reasoningSteps(destination).length) close();
  }

  return <>
    <button type="button" className="quiet chat-model" {...button} data-custom={!!props.custom} disabled={props.disabled}
      data-max={choice?.thinking==="max"} aria-haspopup="dialog" aria-expanded={open}
      aria-label={choice ? translate("{0}：{1}",props.label,`${name} · ${modelLabel(choice)}`) : name}>
      {choice && <HarnessIcon name={harnessName(choice)}/>}<bdi>{name}</bdi>{level && <span>{level}</span>}
    </button>
    <div className="chat-model-popup" inert={saving} {...popup} role="dialog" aria-label={props.label} onToggle={event=>{
      popup.onToggle(event);
      show(event.newState==="open");
      fail("");
    }}>
      {open && !props.disabled && <>
        <ChatModelList current={props.current} custom={props.custom} catalog={catalog} error={error} retry={retry} choose={choose}>
          {failure && <p role="alert">{failure}</p>}
          {choice && setDefault && <button type="button" className="quiet chat-default-action" disabled={saving || !!props.custom && (!selected || selected.hidden)}
            onClick={()=>changeDefault(setDefault)}>{translate(props.custom ? "チャットの既定にする" : "チャットの既定を解除")}</button>}
        </ChatModelList>
        {choice && steps.length>0 && <div className="chat-reasoning" role="group" aria-label={translate("推論強度")}>
          <div className="chat-model-heading">{translate("推論強度")}<bdi>{name}</bdi></div>
          {steps.map(thinking=><button type="button" className="quiet" key={thinking ?? "auto"}
            aria-pressed={choice.thinking===thinking} onClick={async()=>{
              if (choice.thinking===thinking || await props.change({...choice,thinking})) close();
            }}>
            {thinking ? translate(intensity[thinking]) : translate("自動")}
            {choice.thinking===thinking && <Check aria-hidden/>}
          </button>)}
        </div>}
      </>}
    </div>
  </>;
}
