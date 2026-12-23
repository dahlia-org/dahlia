import { Check, ChevronDown } from "lucide-react";
import { approvalModes, limitedApproval, type ApprovalMode } from "../../contract/tool-review";
import { approvalOptions } from "../approval-options";
import { translate } from "../language";
import { useComposerPopover } from "./useComposerPopover";
import "./approval.css";

type Props={mode:ApprovalMode; workerLimit?:ApprovalMode; disabled:boolean; change:(value:ApprovalMode)=>void};

export function ApprovalPicker({mode,workerLimit,disabled,change}:Props) {
  const {button,popup,close}=useComposerPopover('[aria-pressed="true"]');
  const {title,Icon,description}=approvalOptions[mode];
  function choose(value:ApprovalMode) {
    close();
    if (!disabled && value!==mode) change(value);
  }
  return <>
    <button className="quiet approval-trigger" type="button" {...button} disabled={disabled} data-approval={mode}
      aria-label={translate("この会話の承認方法：{0}",translate(title))} aria-description={`${translate(title)} · ${translate(description)}`}>
      <Icon aria-hidden/><span>{translate(title)}</span><ChevronDown aria-hidden/>
    </button>
    <div className="approval-picker" {...popup} aria-label={translate("この会話の承認方法")}>
      <header><strong>{translate("この会話の承認方法")}</strong><small>{translate("次の操作から適用")}</small></header>
      <p>{workerLimit ? translate("手動で選んだ外部 MCP に適用します。ワーカーの上限：{0}",translate(approvalOptions[workerLimit].title))
        : translate("外部 MCP の呼び出し、設定の変更、Agent の予定と役割の変更が対象です。")}</p>
      {approvalModes.map(value=>{
        const {Icon,title,description}=approvalOptions[value];
        const blocked=workerLimit && limitedApproval(value,workerLimit)!==value;
        return <button type="button" key={value} disabled={disabled || blocked} className="quiet" aria-pressed={value===mode} data-approval={value} onClick={()=>choose(value)}>
          <Icon aria-hidden/><span><strong>{translate(title)}</strong><small>{translate(description)}</small></span>
          {value===mode && <Check aria-hidden/>}
        </button>;
      })}
    </div>
  </>;
}
