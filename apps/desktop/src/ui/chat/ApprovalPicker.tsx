import { createContext } from "react";
import { Check, ChevronDown, Settings } from "lucide-react";
import { approvalModes, type ApprovalMode } from "../../contract/tool-review";
import { approvalOptions } from "../approval-options";
import { translate } from "../language";
import { useComposerPopover } from "./useComposerPopover";
import "./approval.css";

export type ApprovalControls={mode:ApprovalMode; disabled:boolean; change:(value:ApprovalMode)=>void; openReview:()=>void};
export const ApprovalPanel=createContext<[ApprovalControls|undefined,(controls?:ApprovalControls)=>void] | null>(null);

export function ApprovalPicker({panel,mode,disabled,change,openReview}:ApprovalControls & {panel?:boolean}) {
  const {button,popup,close}=useComposerPopover('[aria-pressed="true"]',panel ? "end" : "start",panel ? "auto" : "above");
  const {title,Icon,description}=approvalOptions[mode];
  function choose(value:ApprovalMode) {
    close();
    if (!disabled && value!==mode) change(value);
  }
  return <>
    <button className="quiet approval-trigger" type="button" {...button} disabled={disabled} data-approval={mode}
      aria-label={translate("この会話の承認方法：{0}",translate(title))} aria-description={`${translate(title)} · ${translate(description)}`}>
      {!panel && <Icon aria-hidden/>}<span>{translate(title)}</span>{panel && <ChevronDown aria-hidden/>}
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
