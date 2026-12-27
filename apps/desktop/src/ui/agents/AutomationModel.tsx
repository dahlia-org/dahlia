import { useEffect, useRef } from "react";
import { agentModelKind, agentModelKinds, type AgentModelKind, type AgentModelState } from "../../contract/agent-model";
import { harnessName } from "../../contract/provider";
import type { Client } from "../../contract/api";
import { useChatCatalog } from "../chat/ChatModel";
import type { Catalog } from "../model-catalog";
import { translate } from "../language";
import { automationLabel, type useAutomationDraft } from "./automation-model";
import { BotModel } from "./BotModel";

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

function ModelPanel({current,draft,focus,models}:PanelProps) {
  const {kind,edit,conflict,reset,select}=draft;
  const intake=kind==="intake";
  const catalog=intake ? models.catalog?.filter(item=>harnessName(item)==="Pi") : models.catalog;
  const error=models.error || (intake && !catalog?.length && models.catalog?.length ? translate("取り込みには Pi のモデルを設定してください。") : "");
  const panel = useRef<HTMLDivElement>(null);
  useEffect(()=>{
    if (!focus) return;
    const target = panel.current!;
    (target.querySelector<HTMLElement>(".chat-model:enabled") ?? target).focus({preventScroll:true});
    target.scrollIntoView({block:"center"});
  },[focus]);
  const choice = edit ? edit.choice : current[kind];
  return <div className="automation-model" data-kind={kind} data-setting={`agent.${kind}Model`} ref={panel} tabIndex={-1}>
    {conflict ? <div role="alert">
      <p>{translate("別の画面で変更されました。現在の設定：{0}",automationLabel(current,kind,catalog))}</p>
      <button type="button" onClick={reset}>{translate("現在の設定を使う")}</button>
    </div> : <>
      <BotModel label={translate(intake ? "取り込みの既定モデル" : "自動実行のモデル")} models={{...models,catalog,error}} value={choice}
        empty={translate(intake ? "取り込み元ごとに選択" : "未選択")} reset={translate(intake ? "取り込みの既定モデルを解除" : "自動実行のモデルを解除")}
        choose={model=>select(model ?? null)}/>
      <small>{translate(intake ? "新しい取り込み元と初めて割り当てる接続で選択されます。既存の送信先や共有の許可は変わりません。" : "モデルを個別に指定していない予定・録音イベント・リマインダーの新規タスクと再試行に使います。待機中のタスクや手動の会話は変わりません。")}</small>
    </>}
  </div>;
}
