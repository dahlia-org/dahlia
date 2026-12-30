import type { Client, State } from "../../contract/api";
import type { SummaryStyle } from "../../contract/ai-preferences";
import type { ModelChoice } from "../../contract/provider";
import { ChatModel, useChatCatalog } from "../chat/ChatModel";
import { EditorDialog } from "../EditorDialog";
import { SummaryStyleSelect } from "../GenerationOptions";
import { translate } from "../language";
import "./output.css";

export type SummaryDraft = {prompt:string; style:SummaryStyle | ""; model?:ModelChoice};

type Props = {
  api:Pick<Client,"models">; changes:EventTarget; generation:State["generation"]; draft:SummaryDraft;
  change:(draft:SummaryDraft)=>void; close:()=>void; submit:()=>Promise<void>; disabled:boolean;
};

export function SummaryRegenerate({api,changes,generation,draft,change,close,submit,disabled}:Props) {
  const models=useChatCatalog(api,changes);
  return <EditorDialog title={translate("要約を再生成")} focus="summary.prompt" dirty={false} commandEnter close={close} save={submit} disabled={disabled}
    submit={generation.summaryConfigured || draft.model ? translate("AI で生成") : translate("AI を設定")}
    actions={<>
      <ChatModel models={models} resetLabel={translate("デフォルト")} label={translate("要約モデル")} current={generation.summaryModel} custom={draft.model} disabled={disabled} align="start"
        change={async model=>{ change({...draft,model:model ?? undefined}); return true; }}/>
      <button type="button" onClick={close}>{translate("キャンセル")}</button>
    </>}>
    <label>{translate("要約スタイル")}<SummaryStyleSelect value={draft.style} change={style=>change({...draft,style})} defaultStyle={generation.summaryStyle}/></label>
    <label data-setting="summary.prompt">{translate("追加の指示（任意）")}
      <textarea value={draft.prompt} onChange={event=>change({...draft,prompt:event.target.value})}/></label>
  </EditorDialog>;
}
