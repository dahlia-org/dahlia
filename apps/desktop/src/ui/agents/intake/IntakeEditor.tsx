import { useState } from "react";
import { ShieldCheck } from "lucide-react";
import type { Client } from "../../../contract/api";
import type { ModelChoice } from "../../../contract/provider";
import { canResume, initialRule, intakeRequest, normalizeRule, sameRegistration, unavailableSource, type IntakeRule, type IntakeSource } from "../../../contract/intake";
import { requestError, translate } from "../../language";
import { EditorDialog } from "../../EditorDialog";
import { availableDestination, destinationLabel, resolveDestination } from "../../reasoning";
import { RuleFields } from "./RuleFields";
import { IntakeSetup, useIntakeCatalog } from "./IntakeCatalog";
import { BotModel } from "../BotModel";
import { bindingReason } from "./labels";
import { RouteFields } from "../RouteFields";
import { intakeRoute, routeSharing, type BotThreads } from "../automation-route";

type Props={api:Client; changes:EventTarget; agent:string; initial?:IntakeSource; defaultModel?:ModelChoice|null; restricted:boolean; threads?:BotThreads; close:()=>void};

function preview(service:string,rule:IntakeRule) {
  try { return {prompt:intakeRequest(service,normalizeRule(service,rule))}; }
  catch (reason) { return {error:requestError(reason)}; }
}

export function IntakeEditor({api,changes,agent,initial,defaultModel,restricted,threads,close}:Props) {
  const offline=restricted || initial && !canResume(initial);
  const {catalog,failure,retry}=useIntakeCatalog(api,agent,offline ? "offline" : "all");
  const [selected,select]=useState(initial?.connection);
  const [draft,edit]=useState(initial?.rule);
  const connection=selected ?? catalog?.connections[0];
  const rule=draft ?? (connection && {...initialRule(connection.service),route:intakeRoute});
  const [destination,choose]=useState(initial ? initial.destination : defaultModel ?? undefined);
  const [dirty,mark]=useState(false);
  const [enabled,confirm]=useState(false);
  const [keepToolDetails,keep]=useState(initial?.keepToolDetails ?? false);
  function changed() { mark(true); confirm(false); }
  const title=translate(initial ? "取り込み元を編集" : "取り込み元を追加");
  const missing=catalog && (!catalog.connections.length || !catalog.models.length);
  const connected=connection && catalog?.connections.find(item=>sameRegistration(item,connection));
  const available=connected && destination && resolveDestination(destination,catalog?.models) && availableDestination(catalog?.models,destination);
  const {prompt,error}=connection && rule ? preview(connection.service,rule) : {};
  async function save() {
    if (!connection || !rule || !destination || restricted && (enabled || !initial)) return;
    const previous=initial && {id:initial.id,revision:initial.revision};
    await api.saveIntake({agent,connection,rule,destination,previous,enabled,keepToolDetails:enabled && keepToolDetails});
    close();
  }
  return <EditorDialog title={title} close={close} save={save} dirty={dirty} submit={translate(enabled ? "保存して有効にする" : "停止中で保存")}
    disabled={!prompt || !destination || ((!available || restricted) && (!initial || enabled)) || !!initial && !dirty}>
    {restricted ? <small role="status">{translate("取り込みが禁止されています。条件だけを編集できます。")}</small> : initial && !canResume(initial) ? <small role="status">{bindingReason(initial)}</small> : failure || missing && !initial ?
      <IntakeSetup retry={retry} changes={changes} close={dirty ? undefined : close}
        message={failure || translate(!catalog?.connections.length ? "まずメールや Slack などのサービスを接続してください。" : "「AI アカウント」で接続先を設定してください。")}/>
      : !catalog && <small role="status">{translate("読み込み中…")}</small>}
    {connection && rule && (initial || !missing) && <>
      {initial ? <bdi className="intake-address">{connection.service} · {connection.host}</bdi> :
        <label>{translate("読み取るサービス")}<select value={catalog?.connections.findIndex(item=>sameRegistration(item,connection))} onChange={event=>{
          const next=catalog!.connections[Number(event.target.value)]!;
          select(next); edit({...initialRule(next.service),route:rule.route}); keep(false); changed();
        }}>{catalog?.connections.map((item,index)=><option value={index} key={index}>{item.service} · {item.host}</option>)}</select></label>}
      <RuleFields service={connection.service} rule={rule} edit={patch=>{edit({...rule,...patch});changed();}}/>
      <RouteFields route={rule.route} fallback={intakeRoute} threads={threads} legacy={!!initial && !initial.rule.route} intake
        change={route=>{edit({...rule,route});changed();}}/>
      {error ? <small role="alert">{error}</small> : <details className="intake-preview"><summary>{translate("モデルへの依頼を確認")}</summary><p lang="en">{prompt}</p></details>}
      {!offline && <BotModel label={translate("モデル")} models={{catalog:catalog?.models,error:failure,retry}} value={destination}
        empty={translate("取り込み用モデルを選択")} choose={item=>{choose(item);changed();}}/>}
      {!offline && (catalog && !connected ? <small role="alert">{translate(unavailableSource)}</small> : <div className="intake-sharing">
        <strong><ShieldCheck aria-hidden="true"/>{translate("自動取り込みの範囲")}</strong>
        <p>{translate("この Bot に許可された読み取り専用ツールを使います。絞り込みはモデルへの指示で、読み取った結果は選んだモデルに渡ります。")}</p>
        {connected && <small>{translate("Bot のツール名：{0}",`mcp__${connected.server}__*`)}</small>}
        <p>{translate("初回は過去24時間が対象です。依頼・応答とツール名・成否は履歴に保存します。選んだ項目はタスクの履歴にも残ります。")}</p>
        <label className="intake-retention"><input type="checkbox" checked={keepToolDetails} onChange={event=>{keep(event.target.checked);changed();}}/>
          <span>{translate("ツールの引数と結果もこの Mac に保存する")}<small>{translate("受信箱に追加しなかったメールや投稿の本文も含まれます。取り込み元を停止するとオフになり、保存済みの詳細は履歴から削除できます。")}</small></span>
        </label>
        <label className="intake-consent"><input type="checkbox" checked={enabled} disabled={!available || !prompt} onChange={event=>{confirm(event.target.checked);mark(true);}}/>
          <span>{destination ? translate("{0} への共有を許可して有効にする",destinationLabel(destination,catalog?.models)) : translate("モデルを選ぶと有効にできます")}
            {destination && rule.route && <small>{routeSharing(rule.route,destinationLabel(destination,catalog?.models))}</small>}</span></label>
        {initial?.enabled && !enabled && <small>{translate("チェックを外して保存すると、現在の取り込みは停止します。")}</small>}
      </div>)}
    </>}
  </EditorDialog>;
}
