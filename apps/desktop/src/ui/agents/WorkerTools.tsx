import { useId, useState } from "react";
import type { Agent } from "../../contract/assistant";
import { approvalModes, type ApprovalMode } from "../../contract/tool-review";
import { allMeetingTools, canRecordIntake, meetingSearchNames, toggleWorkerTool, workerMeetingTools, workerToolLock } from "../../contract/agent-tools";
import { ChevronRight, LockKeyhole } from "lucide-react";
import { translate } from "../language";
import { approvalOptions } from "../approval-options";
import { meetingAccessLabels } from "../meeting-access";
import "./worker-tools.css";

const lockLabels = {package:"パッケージの制限", paused:"一括停止中", pattern:"禁止パターンに一致"} as const;

function parsePatterns(value: string) {
  return [...new Set(value.split(/[,、\n]/).map(item => item.trim()).filter(Boolean))];
}

export function WorkerApproval({mode,change,showHelp=true}:{mode:ApprovalMode;change:(mode:ApprovalMode)=>void;showHelp?:boolean}) {
  const id=useId();
  const {Icon,description}=approvalOptions[mode];
  return <div className="worker-approval" data-setting="agent.workerApproval" data-approval={mode}>
    <label><Icon aria-hidden/>{translate("ワーカーの承認方法")}
      <select aria-describedby={id} value={mode} onChange={event=>change(event.target.value as ApprovalMode)}>
        {approvalModes.map(value=><option key={value} value={value}>{translate(approvalOptions[value].title)}</option>)}
      </select>
    </label>
    <small hidden={!showHelp} id={id}>{translate("タスクの会話で手動で選ぶ外部 MCP が対象です。会話ごとに、より厳しく設定できます。自動実行には接続を追加しません。")}</small>
    <small hidden={!showHelp} role="status">{translate(description)}</small>
  </div>;
}

export function WorkerTools({agent, change}: {agent: Agent; change: (denied: string[]) => void}) {
  const denied = agent.workerDenied ?? [];
  const [patterns, setPatterns] = useState(() => denied.join(", "));
  const restricted = agent.workerDenied === null;
  const blocked = denied.includes(allMeetingTools);
  const policy = agent.bundle?.tools;
  const available = workerMeetingTools(policy,agent.workerDenied);
  function replace(values: string[]) {
    setPatterns(values.join(", "));
    change(values);
  }
  return <details className="worker-tools" data-setting="agent.workerDeniedTools">
    <summary><ChevronRight aria-hidden="true"/>{translate("ワーカーのツール")}<span role="status">{available.length ? translate("会議の読み取り · {0}/{1}", available.length, meetingSearchNames.length)
      : translate("会議検索なし")}</span></summary>
    {restricted ? <p role="alert">{translate("禁止設定を読み込めません。再設定するまでタスクは実行できません。")}
      <button type="button" onClick={() => replace(["*"])}>{translate("すべて禁止して再設定")}</button></p> : <div className="worker-limits">
      <small>{translate("単発タスクで許可できる範囲です。設定だけで会議を共有することはありません。")}</small>
      <div className="worker-meetings">
        <label><input type="checkbox" checked={blocked} onChange={() => replace(blocked ? denied.filter(item => item !== allMeetingTools)
          : [...denied, allMeetingTools])}/>{translate("会議の読み取りを一括停止")}</label>
        {meetingSearchNames.map(name=>{
          const lock = workerToolLock(policy,denied,name);
          return <label key={name} aria-description={name} data-lock={lock}>
            <input type="checkbox" value={name} disabled={!!lock} checked={available.includes(name)} onChange={()=>replace(toggleWorkerTool(policy,denied,name))}/>
            <span>{translate(meetingAccessLabels[name])}</span>
            {lock && <small><LockKeyhole aria-hidden="true"/>{translate(lockLabels[lock])}</small>}
          </label>;
        })}
      </div>
      <label>{translate("禁止するツール")}<textarea rows={2} spellCheck={false} aria-label={translate("禁止するツール")}
        value={patterns} placeholder="get_meeting_transcript, query_*" onChange={event => {
          setPatterns(event.target.value);
          change(parsePatterns(event.target.value));
        }}
        onBlur={() => setPatterns(denied.join(", "))}/></label>
      <small>{translate("カンマで区切ります。* は任意の文字列に一致します。禁止は許可より優先されます。")}</small>
      <small>{translate("外部取り込みの読み取りも制限できます。例：mcp__gmail__list_*")}</small>
      {!canRecordIntake(agent.bundle?.tools,denied) && <small role="status">{translate("event_record が禁止されています。保存すると、この Agent の取り込み元はすべて停止します。")}</small>}
    </div>}
  </details>;
}
