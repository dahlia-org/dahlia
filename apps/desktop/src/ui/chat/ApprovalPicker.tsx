import { Check, Settings } from "lucide-react";
import { approvalModes, type ApprovalMode } from "../../contract/tool-review";
import { approvalOptions } from "../approval-options";
import { translate } from "../language";
import { useComposerPopover } from "./useComposerPopover";
import "./approval.css";

type Props={mode:ApprovalMode; disabled:boolean; change:(value:ApprovalMode)=>void; openReview:()=>void};

export function ApprovalPicker({mode,disabled,change,openReview}:Props) {
  const {button,popup,close}=useComposerPopover('[aria-pressed="true"]');
  const {title,Icon,description}=approvalOptions[mode];
  function choose(value:ApprovalMode) {
    close();
    if (!disabled && value!==mode) change(value);
  }
  return <>
    <button className="quiet approval-trigger" type="button" {...button} disabled={disabled} data-approval={mode}
      aria-label={translate("この会話の承認方法：{0}",translate(title))} aria-description={`${translate(title)} · ${translate(description)}`}>
      <Icon aria-hidden/><span>{translate(title)}</span>
    </button>
    <div className="approval-picker" {...popup} aria-label={translate("この会話の承認方法")}>
      <header><strong>{translate("この会話の承認方法")}</strong><small>{translate("次の操作から適用")}</small></header>
      {approvalModes.map(value=>{
        const {Icon,title,description}=approvalOptions[value];
        return <div className="approval-option" key={value}>
          <button type="button" disabled={disabled} className="quiet" aria-pressed={value===mode} data-approval={value} onClick={()=>choose(value)}>
            <Icon aria-hidden/><span><strong>{translate(title)}</strong><small>{translate(description)}</small></span>
            {value===mode && <Check aria-hidden/>}
          </button>
          {value==="autoReview" && <button className="quiet review-settings-trigger" type="button"
            aria-label={translate("AI 審査の設定")} aria-haspopup="dialog" disabled={disabled}
            onClick={()=>{close();openReview();}}>
            <Settings aria-hidden/>
          </button>}
        </div>;
      })}
    </div>
  </>;
}
