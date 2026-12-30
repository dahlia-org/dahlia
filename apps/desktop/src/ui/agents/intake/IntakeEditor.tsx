import { useState, type ReactNode } from "react";
import { Plug } from "lucide-react";
import type { Client } from "../../../contract/api";
import type { ModelChoice } from "../../../contract/provider";
import { canResume, initialRule, intakeRequest, normalizeRule, unavailableSource, type IntakeRule, type IntakeSource } from "../../../contract/intake";
import { requestError, translate } from "../../language";
import { EditorDialog } from "../../EditorDialog";
import { availableDestination, destinationLabel, resolveDestination } from "../../reasoning";
import { intakeKind } from "../../../contract/gateway";
import { AutomationTrigger, type TriggerKind } from "../AutomationPicker";
import { RuleFields, RuleOptions, type RuleDraft } from "./RuleFields";
import { intakeSelection, intakeTrigger, IntakeSetup, useIntakeCatalog } from "./IntakeCatalog";
import { bindingReason, connectionLabel, frequency } from "./labels";

export type TriggerDraft={agent:string;connection?:IntakeSource["connection"];rules:Partial<Record<NonNullable<ReturnType<typeof intakeKind>>,RuleDraft>>};
type Create={draft?:TriggerDraft;change:(draft:TriggerDraft)=>void;dirty:boolean;kind:Exclude<TriggerKind,"schedule"|"calendar">;heading:ReactNode;source:ReactNode;botPicker:ReactNode;name:string;saved:()=>void};
type Props={create?:Create;resume?:boolean;api:Client; changes:EventTarget; agent:string; initial?:IntakeSource; model?:ModelChoice|null; restricted:boolean; close:()=>void};

function preview(service:string,rule:IntakeRule) {
  try { return {prompt:intakeRequest(service,normalizeRule(service,rule))}; }
  catch (reason) { return {error:requestError(reason)}; }
}

export function IntakeEditor({api,changes,agent,create,initial,resume,model:destination,restricted,close}:Props) {
  const offline=!agent || restricted || initial && !canResume(initial);
  const {catalog,failure,retry}=useIntakeCatalog(api,agent,offline ? "offline" : "all");
  const [draft,edit]=useState<RuleDraft|undefined>(initial?.rule);
  const savedConnection=initial?.connection ?? (create?.draft?.agent===agent ? create.draft.connection : undefined);
  const kind=create?.kind ?? (savedConnection && intakeTrigger(savedConnection.service));
  const {choices,connection,selected:connected,picker,unverified}=intakeSelection(catalog?.connections ?? [],kind,savedConnection,catalog?.partial);
  const service=connection?.service ?? create?.kind ?? "other";
  // Other MCP can switch between mail filters and a free-text connector.
  const fields=intakeKind(service) ?? "other";
  const defaults=initialRule(service);
  const rule:RuleDraft|undefined=create ? {...(create.draft?.rules[fields] ?? defaults),name:create.name.trim() || defaults.name} : draft;
  const [dirty,mark]=useState(false);
  const [keepToolDetails,keep]=useState(initial?.keepToolDetails ?? false);
  const title=translate(initial ? "オートメーションを編集" : "オートメーションを作成");
  const missing=catalog && !choices.length;
  const available=connected && destination && resolveDestination(destination,catalog?.models) && availableDestination(catalog?.models,destination);
  const {prompt,error}=connection && rule ? preview(connection.service,rule) : {};
  const enabled=!!available && !offline && (!initial || initial.enabled || !!resume);
  const disabled=!agent || !prompt || (!initial && !connected) || (!!initial && !dirty && !resume) ||
    (!!resume && !enabled) || (!!initial?.enabled && !offline && !catalog && !failure);
  async function save(active=enabled) {
    if (!connection || !rule || disabled) return;
    const previous=initial && {id:initial.id,revision:initial.revision};
    const {previous:_previous,restore:_restore,...savedRule}=rule;
    await api.saveIntake({agent,connection,rule:savedRule,previous,enabled:active,keepToolDetails:active && keepToolDetails});
    if (create) create.saved(); else close();
  }
  function update(patch:Partial<RuleDraft>) {
    if (!rule) return;
    const next={...rule,...patch};
    if (create) create.change({agent,connection,rules:{...create.draft?.rules,[fields]:next}}); else edit(next);
    mark(true);
  }
  const heading=create?.heading ?? (rule && <input className="automation-name" aria-label={translate("取り込み元の名前")}
    required maxLength={512} value={rule.name} onChange={event=>update({name:event.target.value})}/>);
  const submit=resume ? "再開" : !enabled ? "停止中で保存" : initial ? "保存" : "保存して有効にする";
  return <EditorDialog title={title} heading={heading} close={close} save={save} dirty={dirty || !!create?.dirty}
    alternative={create && enabled ? {label:translate("停止中で保存"),save:()=>save(false)} : undefined}
    submit={translate(submit)} disabled={disabled}>
    <div className="external-automation">
      {create?.source ?? <AutomationTrigger kind={kind ?? "other"}/>}
      {rule && <RuleFields key={fields} service={service} rule={rule} edit={update}/>}
      {error && <small role="alert">{error}</small>}
      {create ? <div className="trigger-target">
        {create.botPicker}
        {picker && <label className="automation-bot"><Plug aria-hidden/><select required aria-label={translate("読み取るサービス")}
          value={connected ? choices.indexOf(connected) : ""} onChange={event=>{
            create.change({agent,connection:choices[Number(event.target.value)],rules:create.draft?.rules ?? {}});
            keep(false); mark(true);
          }}>
          <option disabled value="">{translate("登録済みの接続を選択")}</option>
          {choices.map((item,index)=><option value={index} key={index}>{connectionLabel(item)}</option>)}
        </select></label>}
      </div> : connection && (picker || !connected) && <bdi className="intake-address">{connectionLabel(connected ?? connection)}</bdi>}
      {!agent ? <small role="status">{translate("外部トリガーには、イベントを受け取る Bot が必要です。")}</small> : restricted ? <small role="status">{translate("取り込みが禁止されています。条件だけを編集できます。")}</small> : initial && !canResume(initial) ? <small role="status">{bindingReason(initial)}</small> : failure || unverified || missing && !initial ?
        <IntakeSetup retry={retry} changes={changes}
          message={failure || (unverified ? translate("接続を確認できません。") : translate("「設定」→「コネクタ」で {0} の接続を追加してください。",defaults.name))}/>
        : !catalog && <small role="status">{translate("読み込み中…")}</small>}
      {rule && <>
        <details className="automation-more intake-filters">
          <summary>{translate("詳細設定")} · {frequency(rule.minutes)}
            {rule.prompt===undefined && (rule.senders.length || rule.domains.length || rule.exclude.length || (fields!=="other" && rule.instructions)) ? " · "+translate("絞り込みあり") : ""}
            {keepToolDetails && " · "+translate("ツールの引数と結果もこの Mac に保存する")}
          </summary>
          <RuleOptions key={fields} service={service} rule={rule} edit={update}/>
          {connection && <details className="intake-preview"><summary>{translate("モデルへの依頼を確認")}</summary>
            {prompt ? <p lang="en">{prompt}</p> : <small>{error}</small>}
          </details>}
          {enabled && connected && <>
            <small>{translate("Bot のツール名：{0}",`mcp__${connected.server}__*`)}</small>
            <p>{translate("初回は過去24時間が対象です。依頼・応答とツール名・成否は履歴に保存します。選んだ項目はタスクの履歴にも残ります。")}</p>
            <label className="intake-retention"><input type="checkbox" checked={keepToolDetails} onChange={event=>{keep(event.target.checked);mark(true);}}/>
              <span>{translate("ツールの引数と結果もこの Mac に保存する")}<small>{translate("受信箱に追加しなかったメールや投稿の本文も含まれます。取り込み元を停止するとオフになり、保存済みの詳細は履歴から削除できます。")}</small></span>
            </label>
          </>}
        </details>
        {!offline && connection && (catalog && !connected ? !unverified && <small role="alert">{translate(unavailableSource)}</small> : <div className="intake-sharing">
          <p>{translate("選んだコネクタの読み取り専用ツールを使います。取り込みモデルには Bot のソウル、メモリーの先頭200行と、絞り込み前の読み取り結果が渡ります。チャット履歴は渡しません。")}</p>
          <span>{destination ? translate("取り込みモデル：{0}",destinationLabel(destination,catalog?.models)) : translate("「設定」→「チャット」で取り込みのモデルを選択してください。")}</span>
          {destination && catalog && !available && <small>{translate("取り込みのモデルを確認してください。")}</small>}
        </div>)}
      </>}
    </div>
  </EditorDialog>;
}
