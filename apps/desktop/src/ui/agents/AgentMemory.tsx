import { Moon } from "lucide-react";
import { defaultDreamTime, type Agent } from "../../contract/assistant";
import { translate } from "../language";
import { memoryStatus } from "../useMemoryStatus";
import { AgentInstructions } from "./AgentInstructions";

type Props = {agent:Agent; edit:(patch:Partial<Agent>)=>void};

export function AgentMemory({agent,edit,startEditing,compact}:Props & {startEditing?:boolean; compact?:boolean}) {
  return <>
    <small>{translate("チャットのたびに、先頭200行を参照情報としてモデルに送ります。")}</small>
    <AgentInstructions memory compact={compact} text={agent.memory} startEditing={startEditing} update={memory=>edit({memory})}/>
  </>;
}

export function AgentDreaming({agent,edit,hasModel,panel}:Props & {hasModel:boolean;panel:boolean}) {
  return <>
    <label className="agent-dreaming">{panel && <Moon aria-hidden/>}<input type="checkbox" checked={agent.dreaming}
      onChange={event=>edit({dreaming:event.target.checked})}/><span>{translate("メモリーの自動整理（Dreaming）")}</span></label>
    {agent.dreaming && <>
      <label className="agent-dream-time">{translate("毎日の整理時刻")}
        <input type="time" required value={agent.dreamTime ?? defaultDreamTime}
          onChange={event=>{if (event.target.value) edit({dreamTime:event.target.value});}}/>
      </label>
      <small>{memoryStatus(agent,hasModel)}</small>
    </>}
  </>;
}
