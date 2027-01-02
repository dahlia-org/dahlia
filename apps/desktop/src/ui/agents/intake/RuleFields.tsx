import { untrack } from "solid-js";
import { Tabs } from "../../../../lib/components/ui/tabs";
import { TriggerConditions } from "../TriggerConditions";
import { intakeKind } from "../../../contract/gateway";
import { normalizeRule, selectionCriteria, conditionFields, intakeIntervals, slackScopes, type IntakeRule } from "../../../contract/intake";
import { language, translate } from "../../language-core";
import { frequency } from "./labels";

export type RuleDraft=IntakeRule & {previous?:{generated:string;text:string};restore?:string};
type Props={service:string; rule:RuleDraft; edit:(change:Partial<RuleDraft>)=>void};
const scopes={channel:"チャンネルへの投稿",dm:"ダイレクトメッセージ",group_dm:"グループ DM",mentions:"メンションと DM のみ",joined:"参加中のチャンネルも含める",all:"未参加のチャンネルも含める"} as const;

function List(props:{label:string;values:string[];placeholder:string;change:(values:string[])=>void}) {
  return <label>{props.label}<input type="text" autocapitalize="none" spellcheck="false" value={props.values.join(",")} placeholder={props.placeholder}
    onInput={event=>props.change(event.currentTarget.value ? event.currentTarget.value.split(/[,、，]/) : [])}/></label>;
}

export function RuleFields(props:Props) {
  const {service,edit}=props;
  const kind=intakeKind(service) ?? "other";
  const custom=()=>props.rule.prompt!==undefined;
  const restore=()=>props.rule.restore;
  function switchMode(mode:string) {
    if ((mode==="prompt")===custom()) return;
    // An incomplete filter must never turn into a broader, runnable prompt.
    let generated="";
    try {
      const filters=normalizeRule(service,{...props.rule,prompt:undefined});
      generated=selectionCriteria(service,filters,language()).join("\n");
    } catch { /* Keep incomplete filters on their own tab. */ }
    if (mode==="filters") {
      edit({prompt:undefined,previous:{generated,text:props.rule.prompt ?? ""}});
    } else {
      const draft=props.rule.previous;
      const changed=draft && draft.generated!==generated;
      edit({prompt:draft && !changed ? draft.text : generated,
        restore:changed && draft.text!==draft.generated ? draft.text : restore()});
    }
  }
  const dm=()=>props.rule.scope==="dm" || props.rule.scope==="group_dm";
  const fields=()=>conditionFields[kind].filter(field=>!dm() || field!=="channel");
  const conditions=()=>props.rule.conditions ?? [];
  const prompt=<div class="intake-prompt">
      <textarea aria-label={translate("取り込む条件")} rows={7} required maxlength={32000} value={props.rule.prompt ?? props.rule.instructions}
        placeholder={translate(kind==="slack" ? "例：#support の投稿と DM から、A 社の契約更新に関する依頼だけを拾う" :
          kind==="mail" ? "例：宛先にかかわらず、A 社から届いた見積もりの依頼だけを拾う" : "例：返信が必要な依頼や、期限の変更を拾う")}
        onInput={event=>edit(custom() ? {prompt:event.currentTarget.value,restore:undefined} : {instructions:event.currentTarget.value})}/>
      {custom() && <small>{translate("この文章をもとに新着を絞り込みます。")}</small>}
      {custom() && restore() && <button class="quiet" type="button" onClick={()=>{edit({prompt:restore(),restore:undefined});}}>
        {translate("前の自由記述に戻す")}
      </button>}
    </div>;
  if (kind==="other") return prompt;
  return <div class="intake-criteria"><Tabs label={translate("取り込む条件")} value={custom() ? "prompt" : "filters"} select={switchMode}
    items={[{value:"filters",label:translate("条件指定"),content:()=><div class="trigger-conditions">
      <small>{translate("すべての条件に合う新着をイベント受信箱に追加します。対応は Bot が判断します。")}</small>
      {kind==="slack" ? <div class="slack-target">
        <select class="slack-event" aria-label={translate("Slack で読む範囲")} value={props.rule.scope} onChange={event=>{
          const scope=slackScopes[event.currentTarget.selectedIndex]!;
          edit({scope,conditions:scope==="dm" || scope==="group_dm" ? conditions().filter(row=>row.field!=="channel") : conditions()});
        }}>
          {slackScopes.map(scope=><option value={scope}>{translate(scopes[scope])}</option>)}
        </select>
        {dm() ? <List label={translate("相手（任意）")} values={props.rule.people ?? []} placeholder="@alex, @sam" change={people=>edit({people})}/>
          : props.rule.scope!=="mentions" && <List label={translate("含めるチャンネル")} values={props.rule.include} placeholder="#team, #project" change={include=>edit({include})}/>}
      </div> : <label><input type="checkbox" checked={props.rule.direct} onInput={event=>edit({direct:event.currentTarget.checked})}/> {translate("To または Cc が自分宛てのメールのみ")}</label>}
      <TriggerConditions fields={fields()} defaultField={kind==="slack" ? "text" : "sender"} conditions={conditions()}
        change={conditions=>edit({conditions})}/>
    </div>},
      {value:"prompt",label:translate("自由記述"),content:()=>prompt}]}/>
  </div>;
}

export function RuleOptions(props:Props) {
  const {service,edit}=props;
  const kind=intakeKind(service);
  const supplemental=untrack(()=>!!props.rule.instructions);
  const intervals=()=>intakeIntervals.some(value=>value===props.rule.minutes) ? intakeIntervals : [...intakeIntervals,props.rule.minutes].sort((left,right)=>left-right);
  return <>
    <label>{translate("実行間隔")}<select value={props.rule.minutes} onChange={event=>edit({minutes:Number(event.currentTarget.value)})}>
        {intervals().map(minutes=><option value={minutes}>{frequency(minutes)}</option>)}</select></label>
    {props.rule.prompt===undefined && <>
    {kind!=="other" && supplemental && <label>{translate("取り込む条件（任意）")}
      <textarea rows={3} maxlength={32000} value={props.rule.instructions}
        placeholder={props.rule.conditions?.length || ["channel","dm","group_dm"].includes(props.rule.scope) ? "" : translate(kind==="slack"
          ? "空欄なら、返信や対応が必要な Slack 投稿と期限の変更を拾います。" : "空欄なら、返信や対応が必要なメールと期限の変更を拾います。")}
        onInput={event=>edit({instructions:event.currentTarget.value})}/></label>}
    {kind==="slack" ? props.rule.scope!=="dm" && props.rule.scope!=="group_dm" && <>
        <List label={translate("除外するチャンネル")} values={props.rule.exclude} placeholder="#social, #random" change={exclude=>edit({exclude})}/>
        <small>{translate("複数指定はカンマ区切り。除外したチャンネルのメンションも対象外です。")}</small>
      </> : <>
        <List label={translate("送信者を限定")} values={props.rule.senders} placeholder={kind==="mail" ? "name@example.com" : "alex, sam"} change={senders=>edit({senders})}/>
        <List label={translate("許可するドメイン")} values={props.rule.domains} placeholder="example.com" change={domains=>edit({domains})}/>
        <small>{translate("カンマ区切り。送信者かドメイン（サブドメインを含む）が一致するものを残します。空欄なら制限しません。")}</small>
      </>}
    </>}
  </>;
}
