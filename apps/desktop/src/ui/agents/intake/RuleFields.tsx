import { useRef } from "react";
import { Tabs, TabsList, TabsTrigger, TabsContent } from "../../../../lib/components/ui/tabs";
import { TriggerConditions } from "../TriggerConditions";
import { intakeKind } from "../../../contract/gateway";
import { normalizeRule, selectionCriteria, conditionFields, intakeIntervals, slackScopes, type IntakeRule } from "../../../contract/intake";
import { language, translate } from "../../language";
import { frequency } from "./labels";

export type RuleDraft=IntakeRule & {previous?:{generated:string;text:string};restore?:string};
type Props={service:string; rule:RuleDraft; edit:(change:Partial<RuleDraft>)=>void};
const scopes={channel:"チャンネルへの投稿",dm:"ダイレクトメッセージ",group_dm:"グループ DM",mentions:"メンションと DM のみ",joined:"参加中のチャンネルも含める",all:"未参加のチャンネルも含める"} as const;

function List({label,values,placeholder,change}:{label:string;values:string[];placeholder:string;change:(values:string[])=>void}) {
  return <label>{label}<input type="text" autoCapitalize="none" spellCheck={false} value={values.join(",")} placeholder={placeholder}
    onChange={event=>change(event.target.value ? event.target.value.split(/[,、，]/) : [])}/></label>;
}

export function RuleFields({service,rule,edit}:Props) {
  const kind=intakeKind(service) ?? "other";
  const custom=rule.prompt!==undefined;
  const {restore}=rule;
  function switchMode(mode:string) {
    // An incomplete filter must never turn into a broader, runnable prompt.
    let generated="";
    try {
      const filters=normalizeRule(service,{...rule,prompt:undefined});
      generated=selectionCriteria(service,filters,language()).join("\n");
    } catch { /* Keep incomplete filters on their own tab. */ }
    if (mode==="filters") {
      edit({prompt:undefined,previous:{generated,text:rule.prompt ?? ""}});
    } else {
      const draft=rule.previous;
      const changed=draft && draft.generated!==generated;
      edit({prompt:draft && !changed ? draft.text : generated,
        restore:changed && draft.text!==draft.generated ? draft.text : restore});
    }
  }
  const dm=rule.scope==="dm" || rule.scope==="group_dm";
  const fields=conditionFields[kind].filter(field=>!dm || field!=="channel");
  const conditions=rule.conditions ?? [];
  const prompt=<div className="intake-prompt">
      <textarea aria-label={translate("取り込む条件")} rows={7} required maxLength={32000} value={rule.prompt ?? rule.instructions}
        placeholder={translate(kind==="slack" ? "例：#support の投稿と DM から、A 社の契約更新に関する依頼だけを拾う" :
          kind==="mail" ? "例：宛先にかかわらず、A 社から届いた見積もりの依頼だけを拾う" : "例：返信が必要な依頼や、期限の変更を拾う")}
        onChange={event=>edit(custom ? {prompt:event.target.value,restore:undefined} : {instructions:event.target.value})}/>
      {custom && <small>{translate("この文章をもとに新着を絞り込みます。")}</small>}
      {custom && restore && <button className="quiet" type="button" onClick={()=>{edit({prompt:restore,restore:undefined});}}>
        {translate("前の自由記述に戻す")}
      </button>}
    </div>;
  if (kind==="other") return prompt;
  return <Tabs className="intake-criteria" value={custom ? "prompt" : "filters"} onValueChange={switchMode}>
    <TabsList className="intake-mode" aria-label={translate("取り込む条件")}>
      <TabsTrigger value="filters">{translate("条件指定")}</TabsTrigger>
      <TabsTrigger value="prompt">{translate("自由記述")}</TabsTrigger>
    </TabsList>
    <TabsContent value="prompt">{prompt}</TabsContent>
    <TabsContent value="filters"><div className="trigger-conditions">
      <small>{translate("すべての条件に合う新着をイベント受信箱に追加します。対応は Bot が判断します。")}</small>
      {kind==="slack" ? <div className="slack-target">
        <select className="slack-event" aria-label={translate("Slack で読む範囲")} value={rule.scope} onChange={event=>{
          const scope=slackScopes[event.target.selectedIndex]!;
          edit({scope,conditions:scope==="dm" || scope==="group_dm" ? conditions.filter(row=>row.field!=="channel") : conditions});
        }}>
          {slackScopes.map(scope=><option key={scope} value={scope}>{translate(scopes[scope])}</option>)}
        </select>
        {dm ? <List label={translate("相手（任意）")} values={rule.people ?? []} placeholder="@alex, @sam" change={people=>edit({people})}/>
          : rule.scope!=="mentions" && <List label={translate("含めるチャンネル")} values={rule.include} placeholder="#team, #project" change={include=>edit({include})}/>}
      </div> : <label><input type="checkbox" checked={rule.direct} onChange={event=>edit({direct:event.target.checked})}/> {translate("To または Cc が自分宛てのメールのみ")}</label>}
      <TriggerConditions fields={fields} defaultField={kind==="slack" ? "text" : "sender"} conditions={conditions}
        change={conditions=>edit({conditions})}/>
    </div></TabsContent>
  </Tabs>;
}

export function RuleOptions({service,rule,edit}:Props) {
  const kind=intakeKind(service);
  const supplemental=useRef(!!rule.instructions);
  const intervals=intakeIntervals.some(value=>value===rule.minutes) ? intakeIntervals : [...intakeIntervals,rule.minutes].sort((left,right)=>left-right);
  return <>
    <label>{translate("実行間隔")}<select value={rule.minutes} onChange={event=>edit({minutes:Number(event.target.value)})}>
        {intervals.map(minutes=><option value={minutes} key={minutes}>{frequency(minutes)}</option>)}</select></label>
    {rule.prompt===undefined && <>
    {kind!=="other" && supplemental.current && <label>{translate("取り込む条件（任意）")}
      <textarea rows={3} maxLength={32000} value={rule.instructions}
        placeholder={rule.conditions?.length || ["channel","dm","group_dm"].includes(rule.scope) ? "" : translate(kind==="slack"
          ? "空欄なら、返信や対応が必要な Slack 投稿と期限の変更を拾います。" : "空欄なら、返信や対応が必要なメールと期限の変更を拾います。")}
        onChange={event=>edit({instructions:event.target.value})}/></label>}
    {kind==="slack" ? rule.scope!=="dm" && rule.scope!=="group_dm" && <>
        <List label={translate("除外するチャンネル")} values={rule.exclude} placeholder="#social, #random" change={exclude=>edit({exclude})}/>
        <small>{translate("複数指定はカンマ区切り。除外したチャンネルのメンションも対象外です。")}</small>
      </> : <>
        <List label={translate("送信者を限定")} values={rule.senders} placeholder={kind==="mail" ? "name@example.com" : "alex, sam"} change={senders=>edit({senders})}/>
        <List label={translate("許可するドメイン")} values={rule.domains} placeholder="example.com" change={domains=>edit({domains})}/>
        <small>{translate("カンマ区切り。送信者かドメイン（サブドメインを含む）が一致するものを残します。空欄なら制限しません。")}</small>
      </>}
    </>}
  </>;
}
