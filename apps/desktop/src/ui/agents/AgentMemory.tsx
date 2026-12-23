import type { Agent } from "../../contract/assistant";
import { translate } from "../language";
import { type MemorySource, useMemoryStatus } from "../useMemoryStatus";
import { AgentInstructions } from "./AgentInstructions";

type Props = MemorySource & {agent:Agent; edit:(patch:Partial<Agent>)=>void; startEditing?:boolean; compact?:boolean};

export function AgentMemory({agent,edit,api,changes,startEditing,compact}:Props) {
  const {status,error,retry}=useMemoryStatus({api,changes});
  const sharing=status?.agentMemory && agent.remember;
  const reviewing=sharing && status.memoryReview;
  return <>
    <label><input type="checkbox" checked={agent.remember} disabled={!status?.agentMemory && !agent.remember}
      onChange={event=>edit({remember:event.target.checked,dreaming:agent.dreaming && event.target.checked})}/>
      {translate("対話時にメモリーをモデルへ送る")}</label>
    <label><input type="checkbox" disabled={!reviewing && !agent.dreaming} checked={agent.dreaming}
      onChange={event=>edit({dreaming:event.target.checked})}/>{translate("メモリーの自動整理（Dreaming）")}</label>
    {error ? <small role="alert">{error} <button type="button" onClick={retry}>{translate("再試行")}</button></small>
      : !status ? <small>{translate("読み込み中…")}</small>
      : !status.agentMemory ? <small>{translate("「設定 → メモリー」で全 Agent の共有と自動整理を停止中です。本文は編集できます。")}</small>
      : sharing && !status.memoryReview ? <small>{translate("「設定 → メモリー」で全 Agent の自動整理を停止中です。対話にはメモリーを使います。")}</small>
      : sharing && <small>{translate("自動実行が有効な場合、毎日 4 時以降の待機中に新しい対話とメモリーをモデルへ送り、更新します。参照・添付・会議検索を使った会話とタスクは除きます。")}</small>}
    <AgentInstructions memory compact={compact} text={agent.memory} startEditing={startEditing} update={memory=>edit({memory})}/>
  </>;
}
