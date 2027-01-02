import { createContext, createEffect, For, Show, useContext, type Signal } from "solid-js";
import { Check, Settings, ShieldCheck, ShieldQuestion, TriangleAlert } from "@lucide/solid";
import { Popover } from "../../../lib/components/ui/popover";
import { approvalModes, type ApprovalMode } from "../../contract/tool-review";
import { approvalOptions } from "../approval-options";
import { createTranslator } from "../language";
import "./approval.css";

const icons={ask:ShieldQuestion,autoReview:ShieldCheck,fullAccess:TriangleAlert};

export type ApprovalControls={mode:ApprovalMode;disabled:boolean;openReview:()=>void;change:(mode:ApprovalMode)=>void};
export const BotApproval=createContext<Signal<ApprovalControls|undefined>|null>(null);

export function ApprovalPicker(props:ApprovalControls & {share?:boolean}) {
  const shared=useContext(BotApproval);
  if (shared && props.share) createEffect(()=>true,()=>{
    shared[1](props);
    return ()=>shared[1](current=>current===props ? undefined : current);
  });
  const t=createTranslator();
  const title=()=>t(approvalOptions[props.mode].title);
  function icon() {
    const Icon=icons[props.mode];
    return <Icon aria-hidden="true"/>;
  }
  return <Popover class="approval-picker" initial='[aria-pressed="true"]' disabled={props.disabled}
    label={t("この会話の承認方法：{0}",title())} description={t(approvalOptions[props.mode].description)}
    trigger={<span class="approval-trigger" data-approval={props.mode}>{icon()}{title()}</span>}>
    {close=><>
      <header><strong>{t("この会話の承認方法")}</strong><small>{t("次の操作から適用")}</small></header>
      <For each={approvalModes}>{mode=>{
        const Icon=icons[mode];
        const option=approvalOptions[mode];
        return <div class="approval-option"><button type="button" class="quiet" disabled={props.disabled}
          aria-pressed={props.mode===mode ? "true" : "false"} data-approval={mode}
          onClick={()=>{
            close();
            if (!props.disabled && props.mode!==mode) props.change(mode);
          }}>
          <Icon aria-hidden="true"/><span><strong>{t(option.title)}</strong><small>{t(option.description)}</small></span>
          <Show when={props.mode===mode}><Check aria-hidden="true"/></Show>
        </button>
          <Show when={mode==="autoReview"}><button class="quiet review-settings-trigger" type="button"
            aria-label={t("AI 審査の設定")} aria-haspopup="dialog" disabled={props.disabled}
            onClick={()=>{close();props.openReview();}}><Settings aria-hidden="true"/></button></Show>
        </div>;
      }}</For>
    </>}
  </Popover>;
}
