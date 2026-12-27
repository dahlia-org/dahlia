import { intakeKind } from "../../../contract/gateway";
import { intakeIntervals, slackScopes, type IntakeRule } from "../../../contract/intake";
import { translate } from "../../language";
import { frequency } from "./labels";

type Props={service:string; rule:IntakeRule; edit:(change:Partial<IntakeRule>)=>void};
const scopes={mentions:"メンションと DM のみ",joined:"参加中のチャンネルも含める",all:"未参加のチャンネルも含める"} as const;

function List({label,values,placeholder,change}:{label:string;values:string[];placeholder:string;change:(values:string[])=>void}) {
  return <label>{label}<input type="text" autoCapitalize="none" spellCheck={false} value={values.join(",")} placeholder={placeholder}
    onChange={event=>change(event.target.value ? event.target.value.split(/[,、，]/) : [])}/></label>;
}

export function RuleFields({service,rule,edit}:Props) {
  const kind=intakeKind(service);
  const intervals=intakeIntervals.some(value=>value===rule.minutes) ? intakeIntervals : [...intakeIntervals,rule.minutes].sort((left,right)=>left-right);
  return <>
    <label>{translate(kind==="other" ? "実行する指示" : "取り込む条件（任意）")}<textarea rows={4} maxLength={32000} value={rule.instructions}
      placeholder={translate(kind==="slack" ? "空欄なら、返信や対応が必要な Slack 投稿と期限の変更を拾います。" :
        kind==="mail" ? "空欄なら、返信や対応が必要なメールと期限の変更を拾います。" : "例：返信が必要な依頼や、期限の変更を拾う")}
      onChange={event=>edit({instructions:event.target.value})}/></label>
    <div className="agent-identity">
      <label>{translate("取り込み元の名前")}<input required maxLength={512} value={rule.name} onChange={event=>edit({name:event.target.value})}/></label>
      <label>{translate("実行間隔")}<select value={rule.minutes} onChange={event=>edit({minutes:Number(event.target.value)})}>
        {intervals.map(minutes=><option value={minutes} key={minutes}>{frequency(minutes)}</option>)}</select></label>
    </div>
    <div className="intake-filters">
      {kind==="slack" ? <>
        <label>{translate("Slack で読む範囲")}<select value={rule.scope} onChange={event=>edit({scope:slackScopes.find(scope=>scope===event.target.value)})}>
          {slackScopes.map(scope=><option key={scope} value={scope}>{translate(scopes[scope])}</option>)}</select></label>
        {rule.scope!=="mentions" && <List label={translate("含めるチャンネル")} values={rule.include} placeholder="#team, #project" change={include=>edit({include})}/>}
        <List label={translate("除外するチャンネル")} values={rule.exclude} placeholder="#social, #random" change={exclude=>edit({exclude})}/>
        <small>{translate("複数指定はカンマ区切り。除外したチャンネルのメンションも対象外です。")}</small>
      </> : <>
        {kind==="mail" && <label><input type="checkbox" checked={rule.direct} onChange={event=>edit({direct:event.target.checked})}/> {translate("To または Cc が自分宛てのメールのみ")}</label>}
        <List label={translate("送信者を限定")} values={rule.senders} placeholder={kind==="mail" ? "name@example.com" : "alex, sam"} change={senders=>edit({senders})}/>
        <List label={translate("許可するドメイン")} values={rule.domains} placeholder="example.com" change={domains=>edit({domains})}/>
        <small>{translate("カンマ区切り。送信者かドメイン（サブドメインを含む）が一致するものを残します。空欄なら制限しません。")}</small>
      </>}
    </div>
  </>;
}
