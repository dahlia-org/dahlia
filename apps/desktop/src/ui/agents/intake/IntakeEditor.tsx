import type { JSX } from "@solidjs/web";
import { createMemo, createSignal, Show } from "solid-js";
import { Plug } from "@lucide/solid";
import type { AutomationAPI } from "../automation-api";
import type { ModelChoice } from "../../../contract/provider";
import { canResume, initialRule, intakeRequest, normalizeRule, unavailableSource, type IntakeRule, type IntakeSource } from "../../../contract/intake";
import { requestError, translate } from "../../language-core";
import { EditorDialog } from "../../EditorDialog";
import { availableDestination, destinationLabel, resolveDestination } from "../../reasoning";
import { intakeKind } from "../../../contract/gateway";
import { AutomationTrigger, type TriggerKind } from "../AutomationPicker";
import { RuleFields, RuleOptions, type RuleDraft } from "./RuleFields";
import { intakeSelection, intakeTrigger } from "./intake-selection";
import { IntakeSetup, createIntakeCatalog } from "./IntakeCatalog";
import { bindingReason, connectionLabel, frequency } from "./labels";

export type TriggerDraft={agent:string;connection?:IntakeSource["connection"];rules:Partial<Record<NonNullable<ReturnType<typeof intakeKind>>,RuleDraft>>};
type Create={draft:()=>TriggerDraft|undefined;change:(draft:TriggerDraft)=>void;dirty:()=>boolean;kind:Exclude<TriggerKind,"schedule"|"calendar">;heading:()=>JSX.Element;source:()=>JSX.Element;botPicker:()=>JSX.Element;name:()=>string;saved:()=>void};
type Props={profileError?:string;retryProfile?:()=>void;pending?:boolean;create?:Create;resume?:boolean;api:AutomationAPI; changes:EventTarget; agent:string; initial?:IntakeSource; model?:ModelChoice|null; restricted:boolean; close:()=>void};

function preview(service:string,rule:IntakeRule) {
  try { return {prompt:intakeRequest(service,normalizeRule(service,rule))}; }
  catch (reason) { return {error:requestError(reason)}; }
}

export function IntakeEditor(props:Props) {
  const {api,changes,agent,create,initial,resume,close}=props;
  const offline=()=>!agent || props.restricted || initial && !canResume(initial);
  const {catalog,failure,retry}=createIntakeCatalog(api,agent,()=>offline() ? "offline" : "all");
  const [draft,edit]=createSignal<RuleDraft|undefined>(initial?.rule);
  const savedConnection=()=>initial?.connection ?? (create?.draft()?.agent===agent ? create.draft()?.connection : undefined);
  const kind=create?.kind ?? (initial && intakeTrigger(initial.connection.service));
  const selection=createMemo(()=>intakeSelection(catalog()?.connections ?? [],kind,savedConnection(),catalog()?.partial));
  const connection=()=>selection().connection;
  const connected=()=>selection().selected;
  const service=()=>connection()?.service ?? create?.kind ?? "other";
  const fields=()=>intakeKind(service()) ?? "other";
  const defaults=createMemo(()=>initialRule(service()));
  const rule=createMemo<RuleDraft>(()=>create ? {...(create.draft()?.rules[fields()] ?? defaults()),name:create.name().trim() || defaults().name} : draft()!);
  const [dirty,mark]=createSignal(false);
  const [keepToolDetails,keep]=createSignal(initial?.keepToolDetails ?? false);
  const missing=()=>catalog() && !selection().choices.length;
  const available=()=>connected() && props.model && resolveDestination(props.model,catalog()?.models) && availableDestination(catalog()?.models,props.model);
  const validation=createMemo<{prompt?:string;error?:string}>(()=>connection() ? preview(connection()!.service,rule()) : {});
  const enabled=()=>!!available() && !offline() && (!initial || initial.enabled || !!resume);
  const disabled=()=>!agent || !validation().prompt || (!initial && (!connected() || props.restricted)) || (!!initial && !dirty() && !resume) ||
    (!!resume && !enabled()) || (!!initial?.enabled && !offline() && !catalog() && !failure());
  async function save(active=enabled()) {
    const target=connection();
    if (!target || disabled()) return;
    const previous=initial && {id:initial.id,revision:initial.revision};
    const {previous:_previous,restore:_restore,...savedRule}=rule();
    await api.saveIntake({agent,connection:target,rule:savedRule,previous,enabled:active,keepToolDetails:active && keepToolDetails()});
    if (create) create.saved(); else close();
  }
  function update(patch:Partial<RuleDraft>) {
    const next={...rule(),...patch};
    if (create) create.change({agent,connection:connection(),rules:{...create.draft()?.rules,[fields()]:next}}); else edit(next);
    mark(true);
  }
  const heading=()=>create?.heading() ?? (<input class="automation-name" aria-label={translate("取り込み元の名前")}
    required maxlength={512} value={rule().name} onInput={event=>update({name:event.currentTarget.value})}/>);
  const submit=()=>resume ? "再開" : !enabled() ? "停止中で保存" : initial ? "保存" : "保存して有効にする";
  return <EditorDialog title={translate(initial ? "オートメーションを編集" : "オートメーションを作成")} heading={heading()} close={close} save={save} dirty={dirty() || !!create?.dirty()}
    alternative={create && enabled() ? {label:translate("停止中で保存"),save:()=>save(false)} : undefined}
    submit={translate(submit())} disabled={disabled()}>
    <div class="external-automation">
      {create?.source() ?? <AutomationTrigger kind={kind ?? "other"}/>}
      <Show when={service()} keyed>{value=><RuleFields service={value} rule={rule()} edit={update}/>}</Show>
      {validation().error && <small role="alert">{validation().error}</small>}
      {create ? <div class="trigger-target">
        {create.botPicker()}
        {selection().picker && <label class="automation-bot"><Plug aria-hidden="true"/><select required aria-label={translate("読み取るサービス")}
          value={connected() ? selection().choices.indexOf(connected()!) : ""} onChange={event=>{
            create.change({agent,connection:selection().choices[Number(event.currentTarget.value)],rules:create.draft()?.rules ?? {}});
            keep(false); mark(true);
          }}>
          <option disabled value="">{translate("登録済みの接続を選択")}</option>
          {selection().choices.map((item,index)=><option value={index}>{connectionLabel(item)}</option>)}
        </select></label>}
      </div> : connection() && (selection().picker || !connected()) && <bdi class="intake-address">{connectionLabel(connected() ?? connection()!)}</bdi>}
      {!agent ? <small role="status">{translate("外部トリガーには、イベントを受け取る Bot が必要です。")}</small> :
        props.profileError ? <small role="alert">{props.profileError}<button type="button" onClick={props.retryProfile}>{translate("再試行")}</button></small> :
        props.pending ? <small role="status">{translate("読み込み中…")}</small> : props.restricted ? <small role="status">{translate("取り込みが禁止されています。条件だけを編集できます。")}</small> : initial && !canResume(initial) ? <small role="status">{bindingReason(initial)}</small> : failure() || selection().unverified || missing() && !initial ?
        <IntakeSetup retry={retry} changes={changes}
          message={failure() || (selection().unverified ? translate("接続を確認できません。") : translate("「設定」→「コネクタ」で {0} の接続を追加してください。",defaults().name))}/>
        : !catalog() && <small role="status">{translate("読み込み中…")}</small>}
      <details class="automation-more intake-filters">
          <summary>{translate("詳細設定")} · {frequency(rule().minutes)}
            {rule().prompt===undefined && (rule().senders.length || rule().domains.length || rule().exclude.length || (fields()!=="other" && rule().instructions)) ? " · "+translate("絞り込みあり") : ""}
            {keepToolDetails() && " · "+translate("ツールの引数と結果もこの Mac に保存する")}
          </summary>
          <Show when={service()} keyed>{value=><RuleOptions service={value} rule={rule()} edit={update}/>}</Show>
          {connection() && <details class="intake-preview"><summary>{translate("モデルへの依頼を確認")}</summary>
            {validation().prompt ? <p lang="en">{validation().prompt}</p> : <small>{validation().error}</small>}
          </details>}
          {enabled() && connected() && <>
            <small>{translate("Bot のツール名：{0}",`mcp__${connected()!.server}__*`)}</small>
            <p>{translate("初回は過去24時間が対象です。依頼・応答とツール名・成否は履歴に保存します。選んだ項目はタスクの履歴にも残ります。")}</p>
            <label class="intake-retention"><input type="checkbox" checked={keepToolDetails()} onInput={event=>{keep(event.currentTarget.checked);mark(true);}}/>
              <span>{translate("ツールの引数と結果もこの Mac に保存する")}<small>{translate("受信箱に追加しなかったメールや投稿の本文も含まれます。取り込み元を停止するとオフになり、保存済みの詳細は履歴から削除できます。")}</small></span>
            </label>
          </>}
        </details>
        {!offline() && connection() && (catalog() && !connected() ? !selection().unverified && <small role="alert">{translate(unavailableSource)}</small> : <div class="intake-sharing">
          <p>{translate("選んだコネクタの読み取り専用ツールを使います。取り込みモデルには Bot のソウル、メモリーの先頭200行と、絞り込み前の読み取り結果が渡ります。チャット履歴は渡しません。")}</p>
          <span>{props.model ? translate("取り込みモデル：{0}",destinationLabel(props.model,catalog()?.models)) : translate("「設定」→「チャット」で取り込みのモデルを選択してください。")}</span>
          {props.model && catalog() && !available() && <small>{translate("取り込みのモデルを確認してください。")}</small>}
        </div>)}
    </div>
  </EditorDialog>;
}
