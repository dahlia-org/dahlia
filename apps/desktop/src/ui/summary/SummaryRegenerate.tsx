import { useEffect, useState } from "react";
import type { Client, State } from "../../contract/api";
import type { SummaryStyle } from "../../contract/ai-preferences";
import { sameModel } from "../../contract/generation-models";
import type { ModelOption } from "../../contract/model-visibility";
import type { ModelChoice } from "../../contract/provider";
import { EditorDialog } from "../EditorDialog";
import { SummaryStyleSelect } from "../GenerationOptions";
import { ModelField } from "../ModelField";
import { ReasoningField } from "../ReasoningField";
import { translate } from "../language";

export type SummaryDraft = {prompt:string; style:SummaryStyle | ""; model?:ModelChoice};

type Props = {
  api:Pick<Client,"models">; generation:State["generation"]; draft:SummaryDraft;
  change:(draft:SummaryDraft)=>void; close:()=>void; submit:()=>Promise<void>;
};

export function SummaryRegenerate({api,generation,draft,change,close,submit}:Props) {
  const [catalog,receive]=useState<ModelOption[]>();
  useEffect(()=>{
    let active=true;
    void api.models({}).catch(()=>[]).then(models=>{ if (active) receive(models); });
    return ()=>{ active=false; };
  },[api]);
  const {model}=draft;
  const levels=catalog?.find(item=>sameModel(item,model))?.levels ?? [];
  return <EditorDialog title={translate("要約を再生成")} focus="summary.prompt" dirty={false} commandEnter close={close} save={submit}
    submit={generation.summaryConfigured || model ? translate("AI で生成") : translate("AI を設定")}>
    <div data-setting="summary.model">
      <ModelField label={translate("モデル")} choices={catalog ?? []} value={model} disabled={!catalog} empty={translate("設定の要約モデル")}
        onChange={item=>change({...draft,model:item && {provider:item.provider,model:item.model}})}/>
    </div>
    {model && <ReasoningField levels={levels} value={model.thinking} change={thinking=>change({...draft,model:{...model,thinking}})}/>}
    <label>{translate("要約スタイル")}<SummaryStyleSelect value={draft.style} change={style=>change({...draft,style})} defaultStyle={generation.summaryStyle}/></label>
    <label data-setting="summary.prompt">{translate("追加の指示（任意）")}
      <textarea value={draft.prompt} onChange={event=>change({...draft,prompt:event.target.value})}/></label>
  </EditorDialog>;
}
