import { useState } from "react";
import type { Agent } from "../../contract/assistant";
import { allMeetingTools, allowsMeetingTool, canRecordIntake, meetingSearchNames, toggleWorkerTool, availableMeetingTools, chatToolPolicy, workerToolLock } from "../../contract/agent-tools";
import { ChevronRight, LockKeyhole, Wrench } from "lucide-react";
import { translate } from "../language";
import { meetingAccessLabels } from "../meeting-access";
import "./worker-tools.css";

const lockLabels = {package:"パッケージの制限", paused:"一括停止中", pattern:"禁止パターンに一致"} as const;

function parsePatterns(value: string) {
  return [...new Set(value.split(/[,、\n]/).map(item => item.trim()).filter(Boolean))];
}

export function WorkerTools({agent, change, open}: {agent: Agent; open?:()=>void; change: (denied: string[]) => void}) {
  const denied = agent.workerDenied ?? [];
  const [patterns, setPatterns] = useState<string>();
  const restricted = agent.workerDenied === null;
  const blocked = denied.includes(allMeetingTools);
  const policy = agent.bundle?.tools;
  const available = availableMeetingTools(chatToolPolicy(agent));
  function replace(values: string[]) {
    setPatterns(undefined);
    change(values);
  }
  const count=translate("チャット · {0}/{1}",available.length,meetingSearchNames.length);
  if (open) return <button type="button" className="quiet" data-detail="tools" onClick={open}>
    <Wrench aria-hidden/>{translate("ツール")}<small>{count}</small><ChevronRight aria-hidden/>
  </button>;
  return <section className="worker-tools" data-setting="agent.workerDeniedTools">
    <header>{translate("会議の読み取り")}<small role="status">{count}</small></header>
    {restricted ? <p role="alert">{translate("禁止設定を読み込めません。再設定するまでタスクは実行できません。")}
      <button type="button" onClick={() => replace(["*"])}>{translate("すべて禁止して再設定")}</button></p> : <div className="worker-limits">
      <small>{translate("チェックした項目はチャットで利用できます。タスクではパッケージの制限も適用されます。録音イベントでは対象の会議だけを参照できます。全会議の検索には別途許可が必要です。")}</small>
      <div className="worker-meetings">
        <label><input type="checkbox" checked={blocked} onChange={() => replace(blocked ? denied.filter(item => item !== allMeetingTools)
          : [...denied, allMeetingTools])}/>{translate("会議の読み取りを一括停止")}</label>
        {meetingSearchNames.map(name=>{
          const lock = workerToolLock(policy,denied,name);
          return <label key={name} aria-description={name} data-lock={lock}>
            <input type="checkbox" value={name} disabled={!!lock} checked={available.includes(name)} onChange={()=>replace(toggleWorkerTool(policy,denied,name))}/>
            <span>{translate(meetingAccessLabels[name])}</span>
            {!lock && !allowsMeetingTool(policy,name,true) && <small>{translate("パッケージによりタスクでは利用不可")}</small>}
            {lock && <small><LockKeyhole aria-hidden="true"/>{translate(lockLabels[lock])}</small>}
          </label>;
        })}
      </div>
      <label>{translate("禁止するツール")}<textarea rows={2} spellCheck={false} aria-label={translate("禁止するツール")}
        value={patterns ?? denied.join(", ")} placeholder="get_meeting_transcript, query_*" onChange={event => {
          setPatterns(event.target.value);
          change(parsePatterns(event.target.value));
        }}
        onBlur={() => setPatterns(undefined)}/></label>
      <small>{translate("カンマで区切ります。* は任意の文字列に一致します。禁止は許可より優先されます。")}</small>
      <small>{translate("外部取り込みの読み取りも制限できます。例：mcp__gmail__list_*")}</small>
      {denied.length>0 && <small role="status">{translate("禁止設定がある間は、チャットで外部 MCP を選択できません。")}</small>}
      {!canRecordIntake(agent.bundle?.tools,denied) && <small role="status">{translate("event_record が禁止されています。保存すると、この Bot の取り込み元はすべて停止します。")}</small>}
    </div>}
  </section>;
}
