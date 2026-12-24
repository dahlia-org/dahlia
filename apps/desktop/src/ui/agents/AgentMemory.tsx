import { Moon } from "lucide-react";
import type { Agent } from "../../contract/assistant";
import { translate } from "../language";
import { type MemorySource, useMemoryStatus } from "../useMemoryStatus";
import { AgentInstructions } from "./AgentInstructions";

type Props = {agent:Agent; edit:(patch:Partial<Agent>)=>void};

export function AgentMemory({agent,edit,startEditing,compact}:Props & {startEditing?:boolean; compact?:boolean}) {
  return <>
    <small>{translate("チャットのたびに、先頭200行を参照情報としてモデルに送ります。")}</small>
    <AgentInstructions memory compact={compact} text={agent.memory} startEditing={startEditing} update={memory=>edit({memory})}/>
  </>;
}

export function AgentDreaming({agent,edit,api,changes,panel}:Props & MemorySource & {panel:boolean}) {
  const {status,error,retry}=useMemoryStatus({api,changes});
  return <>
    <label className="agent-dreaming">{panel && <Moon aria-hidden/>}<input type="checkbox" disabled={!status?.memoryReview && !agent.dreaming} checked={agent.dreaming}
      onChange={event=>edit({dreaming:event.target.checked})}/><span>{translate("メモリーの自動整理（Dreaming）")}</span></label>
    {error ? <small role="alert">{error} <button type="button" onClick={retry}>{translate("再試行")}</button></small>
      : !status ? <small>{translate("読み込み中…")}</small>
      : !status.memoryReview ? <small>{translate("「設定 → メモリー」で全 Agent の自動整理を停止中です。対話にはメモリーを使います。")}</small>
      : agent.dreaming && <small>{translate("自動実行が有効な場合、毎日 4 時以降の待機中に新しい対話とメモリーをモデルへ送り、更新します。参照・添付・会議検索を使った会話とタスクは除きます。")}</small>}
  </>;
}
