import { CalendarDays, Check, ChevronDown, Clock, Plug } from "@lucide/solid";
import type { JSX } from "@solidjs/web";
import { Popover } from "../../../lib/components/ui/popover";
import { GmailLogo, SlackLogo } from "./intake/IntakeIcon";
import { translate } from "../language-core";

const sources={schedule:Clock,calendar:CalendarDays,slack:SlackLogo,gmail:GmailLogo,other:Plug};
export type TriggerKind=keyof typeof sources;

export function AutomationPicker<T extends string>(props:{
  label:string; value:T; summary:string; options:readonly T[]; onSelect?:(next:T)=>void;
  children?:JSX.Element; keepOpen?:(value:T)=>boolean; optionLabel?:(value:T)=>string; trigger?:(value:T)=>JSX.Element;
}) {
  const timing=!props.trigger;
  return <Popover label={props.label} description={props.summary} disabled={!props.onSelect && !timing}
    triggerClass={timing ? "automation-timing" : "automation-trigger"} class="automation-menu"
    initial="button[aria-pressed=true]" align={timing ? "end":"start"}
    trigger={<>{props.trigger ? props.trigger(props.value) : <><Clock/><bdi>{props.summary}</bdi></>}
      {(props.onSelect || timing) && <ChevronDown/>}</>}>
    {close=><>
      {props.onSelect && props.options.map(option=><button type="button" value={option} aria-pressed={option===props.value ? "true":"false"}
        onClick={()=>{props.onSelect?.(option);if (!(props.keepOpen?.(option) ?? timing)) close();}}>
        {props.trigger ? props.trigger(option) : props.optionLabel?.(option) ?? option}{option===props.value && <Check/>}
      </button>)}
      {props.children}
    </>}
  </Popover>;
}

export function AutomationTrigger(props:{kind:TriggerKind;change?:(kind:TriggerKind)=>void}) {
  const names={schedule:"スケジュール",calendar:"カレンダー",other:"その他の MCP"} as const;
  const name=(source:TriggerKind)=>source==="slack" ? "Slack" : source==="gmail" ? "Gmail" : translate(names[source]);
  return <AutomationPicker<TriggerKind> label={translate("トリガー")} value={props.kind} options={["schedule","calendar","slack","gmail","other"]}
    summary={name(props.kind)} onSelect={props.change} trigger={source=>{
      const Icon=sources[source];
      return <><Icon aria-hidden="true" data-source={source}/><bdi>{name(source)}</bdi></>;
    }}/>;
}
