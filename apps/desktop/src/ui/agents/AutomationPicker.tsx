import type { ReactNode } from "react";
import { CalendarDays, Check, ChevronDown, Clock, Plug } from "lucide-react";
import { GmailLogo, SlackLogo } from "./intake/IntakeIcon";
import { useComposerPopover } from "../chat/useComposerPopover";
import { translate } from "../language";

const sources={schedule:Clock,calendar:CalendarDays,slack:SlackLogo,gmail:GmailLogo,other:Plug};
export type TriggerKind=keyof typeof sources;

export function AutomationPicker<T extends string>({label,value,summary,options,onSelect,children,trigger,optionLabel,keepOpen}:{
  label:string; value:T; summary:string; options:readonly T[]; onSelect?:(next:T)=>void;
  children?:ReactNode; keepOpen?:(value:T)=>boolean; optionLabel?:(value:T)=>string; trigger?:(value:T)=>ReactNode;
}) {
  const timing=!trigger;
  const {button,popup,close}=useComposerPopover("button[aria-pressed=true]",timing ? "end" : "start","auto");
  return <>
    <button type="button" {...button} className={timing ? "automation-timing" : "automation-trigger"} aria-label={label}
      aria-description={summary} disabled={!onSelect && !children}>
      {trigger ? trigger(value) : <><Clock/><bdi>{summary}</bdi></>}
      {(onSelect || children) && <ChevronDown/>}
    </button>
    <div {...popup} className="automation-menu" aria-label={label}>
      {onSelect && options.map(option=><button key={option} type="button" value={option} aria-pressed={option===value}
        onClick={()=>{onSelect(option);if (!(keepOpen?.(option) ?? !!children)) close();}}>
        {trigger ? trigger(option) : optionLabel?.(option) ?? option}{option===value && <Check/>}
      </button>)}
      {children}
    </div>
  </>;
}

export function AutomationTrigger({kind,change}:{kind:TriggerKind;change?:(kind:TriggerKind)=>void}) {
  const names={schedule:translate("スケジュール"),calendar:translate("カレンダー"),slack:"Slack",gmail:"Gmail",other:translate("その他の MCP")};
  return <AutomationPicker label={translate("トリガー")} value={kind} options={["schedule","calendar","slack","gmail","other"]}
    summary={names[kind]} onSelect={change} trigger={source=>{
      const Icon=sources[source];
      return <><Icon aria-hidden data-source={source}/><bdi>{names[source]}</bdi></>;
    }}/>;
}
