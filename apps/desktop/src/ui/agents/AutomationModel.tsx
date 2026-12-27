import { useEffect, useRef, useState } from "react";
import { ChevronRight, RotateCcw } from "lucide-react";
import { agentModelKind, agentModelKinds, type AgentModelKind, type AgentModelState } from "../../contract/agent-model";
import type { Client } from "../../contract/api";
import { sameModel } from "../../contract/generation-models";
import { useChatCatalog } from "../chat/ChatModel";
import type { Catalog } from "../model-catalog";
import { ModelField } from "../ModelField";
import { translate } from "../language";
import { intensity } from "../reasoning";
import { automationLabel, type useAutomationDraft } from "./automation-model";
import "./automation-model.css";

type Props = {api:Client; changes:EventTarget; draft:ReturnType<typeof useAutomationDraft>; focus?:string};

export function AutomationModels({api,changes,draft,focus}:Props) {
  const models=useChatCatalog(api,changes);
  const {current,failed,reload}=draft;
  if (failed) return <div className="actions" role="alert">{translate("自動実行の設定を読み込めませんでした。")}
    <button type="button" onClick={reload}>{translate("再試行")}</button></div>;
  if (!current) return <small role="status">{translate("読み込み中…")}</small>;
  return <div className="automation-models">{agentModelKinds.map(kind=><ModelPanel key={kind} current={current} draft={draft[kind]}
    focus={agentModelKind(focus)===kind ? focus : undefined} models={models}/>)}</div>;
}

type PanelProps = {current:AgentModelState;draft:Props["draft"][AgentModelKind];focus?:string;models:Catalog};

function ModelPanel({current,draft,focus,models:{catalog,retry}}:PanelProps) {
  const {kind,edit,conflict,reset,select}=draft;
  const intake=kind==="intake";
  const [expanded,expand] = useState(!!focus);
  const panel = useRef<HTMLDivElement>(null);
  const revealed = useRef(false);
  useEffect(()=>{
    if (revealed.current || !expanded || !focus || !catalog) return;
    revealed.current = true;
    const target = panel.current!;
    const effort = focus===`agent.${kind}Effort` && target.querySelector<HTMLElement>("select:enabled");
    const input = effort || target.querySelector<HTMLElement>(".model-field > button:enabled") || target;
    input.focus({preventScroll:true});
    target.scrollIntoView({block:"center"});
  },[expanded,focus,kind,catalog]);
  const choice = edit ? edit.choice : current[kind];
  const label = automationLabel({...current,[kind]:choice},kind,catalog);
  const levels = catalog?.find(item=>sameModel(item,choice ?? undefined))?.levels ?? [];
  const open = expanded || conflict;
  return <div className="automation-model" data-kind={kind} ref={panel} tabIndex={-1}>
    <button className="quiet automation-summary" type="button" aria-expanded={open} onClick={()=>expand(!expanded)}>
      <ChevronRight aria-hidden="true"/><span>{translate(intake ? "取り込みの既定モデル" : "自動実行のモデル")}</span><bdi>{label}</bdi>
    </button>
    {open && <div className="automation-options">
      {conflict ? <div role="alert">
        <p>{translate("別の画面で変更されました。現在の設定：{0}",automationLabel(current,kind,catalog))}</p>
        <button type="button" onClick={reset}>{translate("現在の設定を使う")}</button>
      </div> : !catalog ? <small role="status">{translate("読み込み中…")}</small> : <>
        <div data-setting={`agent.${kind}Model`}>
          <ModelField label={translate("モデル")} choices={catalog} value={choice ?? undefined} empty={translate(intake ? "取り込み元ごとに選択" : "未選択")}
            onChange={model=>{
              if (!sameModel(model,choice ?? undefined)) select(model ? {provider:model.provider,model:model.model} : null);
            }}/>
        </div>
        {!catalog.length && <div className="actions"><small>{translate("「AI アカウント」で接続先を設定してください。")}</small>
          <button type="button" className="quiet" onClick={retry}>{translate("再試行")}</button></div>}
        {choice && (levels.length>0 || choice.thinking) && <label data-setting={`agent.${kind}Effort`}>
          {translate("推論強度")}<select value={choice.thinking ?? ""} onChange={event=>select({...choice,thinking:levels.find(level=>level===event.target.value)})}>
            <option value="">{translate("自動")}</option>
            {choice.thinking && !levels.includes(choice.thinking) && <option disabled value={choice.thinking}>{translate("利用不可")}</option>}
            {levels.map(level=><option value={level} key={level}>{translate(intensity[level])}</option>)}
          </select>
        </label>}
        <small>{translate(intake ? "新しい取り込み元と初めて割り当てる接続で選択されます。既存の送信先や共有の許可は変わりません。" : "モデルを個別に指定していない予定・録音イベント・リマインダーの新規タスクと再試行に使います。待機中のタスクや手動の会話は変わりません。")}</small>
        {choice && <button type="button" className="quiet automation-reset" onClick={()=>select(null)}>
          <RotateCcw/>{translate(intake ? "取り込みの既定モデルを解除" : "自動実行のモデルを解除")}</button>}
      </>}
    </div>}
  </div>;
}
