import { createEffect, createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import type { AIPreferences } from "../../contract/ai-preferences";
import { imagePlan, sameModel, summaryPlan } from "../../contract/generation-models";
import type { ModelOption } from "../../contract/model-visibility";
import type { ModelChoice } from "../../contract/provider";
import { viewRequestTimeoutMs, type RequestClient } from "../../contract/request";
import type { SummaryExportRequests } from "../../contract/library";
import { ChatModel } from "../chat/ChatModel";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { intensity } from "../reasoning";
import { SummaryStyleSelect } from "../summary/SummaryStyleSelect";
import { summaryStyleDescriptions } from "../summary/style-descriptions";
import { SettingRow, SettingsSection } from "./SettingRow";
import "../model-field.css";

type Props={
  settings:AIPreferences & {liveCanvas:boolean};
  update:(patch:Partial<Props["settings"]>)=>void;
  disabled:boolean;
};
export type ModelProps=Props & {catalog:ModelOption[]};

export function ModelField(props:{
  setting:string;label:string;empty:string;choices:ModelOption[];value?:ModelChoice;disabled?:boolean;
  choose:(model:ModelOption|null)=>void;effort?:"summaryThinking"|"intakeThinking";change?:(level:Props["settings"]["summaryThinking"])=>void;
}) {
  const t=createTranslator();
  const selected=createMemo(()=>props.choices.find(item=>sameModel(item,props.value)));
  const levels=()=>selected()?.levels ?? [];
  const level=()=>props.value?.thinking;
  const options=createMemo(()=>{
    const saved=level(),available=levels();
    return saved && !available.includes(saved) ? [saved,...available] : available;
  });
  return <>
    <div class="model-field" data-setting={props.setting}>
      <ChatModel label={props.label} empty={props.empty} catalog={props.choices} current={props.value} custom={!!props.value}
        disabled={!!props.disabled || !props.value && !props.choices.length} choose={props.choose}/>
      <Show when={selected()?.hidden}><small>{t("候補では非表示・選択は維持されます")}</small></Show>
    </div>
    <Show when={props.effort && (level() || levels().some(item=>item!=="off"))}>
      <label data-setting={props.effort==="summaryThinking" ? "summary.reasoningEffort" : "agents.intakeEffort"}>{t("推論強度")}
        <select value={level() ?? ""} onChange={event=>props.change?.(levels().find(item=>item===event.currentTarget.value) ?? "")}>
          <option value="">{t("自動")}</option>
          <For each={options()}>{item=><option value={item} disabled={!levels().includes(item)} selected={item===level()}>
            {t(intensity[item])}{!levels().includes(item) && " · "+t("利用不可")}
          </option>}</For>
        </select>
      </label>
    </Show>
  </>;
}

function SummaryDriveSettings(props:{api:RequestClient<Pick<SummaryExportRequests,"summaryDriveAccount"|"cancelSummaryDriveLogin">>;saving:boolean;email:string;save:(email:string)=>void}) {
  const t=createTranslator();
  const [account,setAccount]=createSignal("");
  const [error,setError]=createSignal("");
  const [pending,setPending]=createSignal<"check"|"login"|null>("check");
  let status!:HTMLDivElement;
  let request=0,signingIn=false;
  async function check(login=false) {
    const id=++request;
    signingIn=login;
    setPending(login ? "login" : "check");setError("");setAccount("");
    try {
      const address=await props.api.summaryDriveAccount(login ? {loginUntil:Date.now()+viewRequestTimeoutMs-1_000} : {});
      if (id===request) setAccount(address);
    } catch (reason) {
      if (id===request) setError(requestError(reason));
    } finally {
      if (id===request) {signingIn=false;setPending(null);}
    }
  }
  createEffect(()=>true,()=>{void check();});
  createEffect(()=>pending(),state=>{
    if (!state && status.parentElement?.contains(document.activeElement)) status.scrollIntoView({block:"nearest"});
  });
  onCleanup(()=>{
    request++;
    if (signingIn) void props.api.cancelSummaryDriveLogin({}).catch(()=>{});
  });
  async function cancel() {
    const id=++request;
    signingIn=false;setPending("check");
    try { await props.api.cancelSummaryDriveLogin({}); }
    catch (reason) { if (id===request) setError(requestError(reason)); }
    if (id===request) setPending(null);
  }
  const mismatch=()=>!!props.email && !!account() && account()!==props.email;
  return <SettingsSection title="Google Drive">
    <SettingRow setting="summary.autoDrive" title={t("要約の生成後に Google Drive に自動保存")}
      description={<>{t("要約を生成するたびに、本文と埋め込み画像、確定した文字起こし全文を新しい Google ドキュメントに保存します。メモは含みません。")}<br/>{t("録音・文字起こし・手動生成（再生成を含む）・一括生成の開始前にオンにしてください。オフにすると送信待ちの処理は取り消され、オンに戻しても開始済みの処理には適用されません。")}</>}>
      <input aria-describedby="summary.autoDrive" type="checkbox" role="switch" checked={!!props.email} disabled={props.saving || !props.email && !account()}
        onChange={event=>{
          const email=event.currentTarget.checked ? account() : "";
          event.currentTarget.checked=!!props.email;
          props.save(email);
        }}/>
    </SettingRow>
    <div ref={status} class="setting-row" aria-live="polite">
      {(props.email || account()) && <strong>{t("保存先は {0} のマイドライブです。",props.email || account())}</strong>}
      {mismatch() && <small>{t("現在の認証先は {0} です。自動保存を停止しています。保存先を変えるには一度オフにしてからオンにしてください。",account())}</small>}
      {error() && <small>{error()}</small>}
      {pending() ? <div class="actions">{t(pending()==="login" ? "gcloud で認証中です。" : "確認中…")}
        {pending()==="login" && <button type="button" onClick={cancel}>{t("キャンセル")}</button>}
      </div> : <>
        {(!account() || mismatch()) && <small>{t("Google Cloud で Drive API と Docs API を有効にし、デスクトップ アプリ用の OAuth クライアントを作成してください。「gcloud で認証」でダウンロードした JSON を選ぶと、ブラウザでの認証後にこの Mac の共通の ADC が更新され、ほかのツールにも影響します。")}</small>}
        <div class="actions">
          {(!account() || mismatch()) && <button type="button" onClick={()=>check(true)}>{t("gcloud で認証")}</button>}
          <button type="button" onClick={()=>check()}>{t("再確認")}</button>
        </div>
      </>}
    </div>
  </SettingsSection>;
}

export function SummarySettings(props:ModelProps & {api:Parameters<typeof SummaryDriveSettings>[0]["api"];saving:boolean;saveDrive:(email:string)=>void}) {
  const {update}=props;
  const t=createTranslator();
  const plan=createMemo(()=>summaryPlan(props.settings));
  return <fieldset disabled={props.disabled} class="details">
    <legend>{t("要約")}</legend>
    {!props.catalog.length && <small>{t("「AI アカウント」で接続先を設定してください。")}</small>}
    <SettingsSection title={t("モデル")}>
      <div class="generation-models">
        <ModelField label={t("要約モデル")} setting="summary.model" empty={t("未選択")} choices={props.catalog}
          value={props.settings.summaryModel ? plan().primary : undefined}
          choose={item=>update({summaryProvider:item?.provider ?? "",summaryModel:item?.model ?? ""})}
          effort="summaryThinking" change={summaryThinking=>update({summaryThinking})}/>
        <ModelField label={t("要約の代替モデル")} setting="summary.fallbackModel" empty={t("使わない")} disabled={!props.settings.summaryModel}
          value={plan().fallback} choices={props.catalog.filter(item=>!sameModel(plan().primary,item))}
          choose={item=>update({summaryFallbackProvider:item?.provider ?? "",summaryFallbackModel:item?.model ?? ""})}/>
        <Show when={plan().fallback}><small>{t("要約できない場合に、同じ会議内容を代替モデルに一度だけ送ります。自動・一括要約にも適用します。")}</small></Show>
      </div>
    </SettingsSection>
    <SettingsSection title={t("スタイルと指示")}
      description={t("生成時にはプロフィール、会議名・参加者・文字起こし・メモ・要約・対象画像の説明・指示を選択したモデルに送信します。チャットや Canvas では Canvas や会話履歴も使用します。")}>
      <SettingRow title={t("要約スタイル")} description={t(summaryStyleDescriptions[props.settings.detail])} setting="summary.style">
        <SummaryStyleSelect value={props.settings.detail} setting disabled={props.disabled} choose={detail => detail && update({detail})}/>
      </SettingRow>
      <SettingRow title={t("要約の指示")} setting="summary-prompt" stacked
        description={t("講演・イベントでは会議向けの初期指示を使いません。編集した指示は全スタイルに反映します。")}>
        <textarea required aria-describedby="summary-prompt" value={props.settings.summaryPrompt} onInput={event => update({summaryPrompt: event.currentTarget.value})}/>
      </SettingRow>
      <SettingRow title={t("文字起こし後に自動で要約する")} setting="summary.afterTranscription">
        <input type="checkbox" role="switch" disabled={!props.settings.summaryModel} checked={props.settings.autoSummary} onChange={event => update({autoSummary: event.currentTarget.checked})}/>
      </SettingRow>
    </SettingsSection>
    <SummaryDriveSettings saving={props.saving} api={props.api} email={props.settings.summaryDriveEmail} save={props.saveDrive}/>
  </fieldset>;
}

export function VisionSettings(props:ModelProps) {
  const {update}=props;
  const t=createTranslator();
  return <fieldset disabled={props.disabled} class="details">
    <legend>{t("画像認識")}</legend>
    <small>{t("スクリーンショットはこの Mac 上で Apple Vision を使って文字認識します。AI による説明の生成は停止中です。")}</small>
    <SettingsSection>
      <ModelField label={t("ライブ Canvas のモデル")} setting="summary.imageModel" empty={t("オフ")} choices={props.catalog.filter(item=>item.vision)}
        value={props.settings.imageModel ? imagePlan(props.settings).primary : undefined}
        choose={item=>update({imageProvider:item?.provider ?? "",imageModel:item?.model ?? ""})}/>
      <SettingRow title={t("次回から録音開始時にライブ Canvas を開始")} setting="meetings.liveCanvas"
        description={t("初版を保存し、確定発話・撮影画像・現在の Canvas を画像認識モデルに自動送信します。録音中でも送信を停止できます。")}>
        <input type="checkbox" role="switch" aria-describedby="meetings.liveCanvas" disabled={!props.settings.imageModel} checked={props.settings.liveCanvas} onChange={event => update({liveCanvas: event.currentTarget.checked})}/>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}

export function WorkspaceSettings(props:Props) {
  const {update}=props;
  const t=createTranslator();
  return <fieldset disabled={props.disabled} class="details">
    <legend>{t("ワークスペース")}</legend>
    <SettingsSection>
      <SettingRow title={t("回答言語")} setting="workspace.outputLanguage">
        <input required value={props.settings.language} onInput={event => update({language: event.currentTarget.value})}/>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}

export function ProfileSettings(props:Props & {switchProfile:(source:"file"|"managed")=>void;busy:boolean}) {
  const {update,switchProfile}=props;
  const t=createTranslator();
  return <fieldset disabled={props.disabled} class="details">
    <legend>{t("プロフィール")}</legend>
    <SettingsSection description={t("切り替えはすぐに保存されます。ファイルを選ぶと、編集中の自己紹介を保存してから切り替えます。生成ごとに UTF-8 の全文を参照し、読めない場合は自己紹介なしで続けます。")}>
      {props.settings.profilePath
        ? <SettingRow title={t("プロフィール（読み取り専用）")} setting="agents.profilePath" stacked><input readonly value={props.settings.profilePath}/></SettingRow>
        : <SettingRow title={t("プロフィール（AI に伝える自己紹介）")} setting="agents.profilePath" stacked>
          <textarea value={props.settings.profile} onInput={event => update({profile: event.currentTarget.value})}/>
        </SettingRow>}
      <div class="actions">
        {props.settings.profilePath && <button type="button" disabled={props.busy} onClick={() => switchProfile("managed")}>{t("アプリに保存したプロフィールに戻す")}</button>}
        <button type="button" disabled={props.busy} onClick={() => switchProfile("file")}>{props.settings.profilePath ? t("参照ファイルを変更") : t("外部テキストファイルを使う")}…</button>
      </div>
    </SettingsSection>
  </fieldset>;
}
