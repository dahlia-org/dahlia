import { useEffect, useRef, useState } from "react";
import type { SummaryExportRequests } from "../../contract/library";
import { viewRequestTimeoutMs, type RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import { modelDisplayName } from "../model-name";
import { BotModel } from "../agents/BotModel";
import { harnessName, type Model } from "../../contract/provider";
import { imagePlan, sameModel, summaryPlan, type GenerationKind } from "../../contract/generation-models";
import { intakeChoice, type AIPreferences } from "../../contract/ai-preferences";
import { SummaryStyleSelect, summaryStyleDescriptions } from "../GenerationOptions";
import { ModelField } from "../ModelField";
import { FallbackNotice } from "../FallbackNotice";
import { ReasoningField } from "../ReasoningField";
import { SettingRow, SettingsSection } from "./SettingRow";

type Props = {
  settings: AIPreferences & {liveCanvas: boolean};
  update: (patch: Partial<AIPreferences & {liveCanvas: boolean}>) => void;
  disabled: boolean;
};

type ModelProps = Props & { catalog: Model[] };

function ModelGroup({settings,update,catalog,kind}:ModelProps & {kind:GenerationKind}) {
  const image = kind==="image";
  const {primary,fallback} = image ? imagePlan(settings) : summaryPlan(settings);
  const choices = image ? catalog.filter(item=>item.vision) : catalog;
  const alternatives = choices.filter(item=>!sameModel(primary,item));
  const levels = choices.find(item=>sameModel(primary,item))?.levels ?? [];
  return <div className="generation-models">
    <div data-setting={image ? "summary.imageModel" : "summary.model"}>
      <ModelField label={image ? translate("ライブ Canvas のモデル") : translate("要約モデル")} choices={choices}
        empty={image ? translate("オフ") : translate("未選択")} value={settings[`${kind}Model`] ? primary : undefined}
        onChange={item=>update({[`${kind}Provider`]:item?.provider ?? "",[`${kind}Model`]:item?.model ?? ""})}/>
    </div>
    {!image && <ReasoningField setting="summary.reasoningEffort" levels={levels} value={settings.summaryThinking}
      change={level=>update({summaryThinking:level ?? ""})}/>}
    {!image && <div data-setting="summary.fallbackModel">
      <ModelField label={translate("要約の代替モデル")} value={fallback} choices={alternatives}
        disabled={!primary.model} empty={translate("使わない")} onChange={item=>update({
          [`${kind}FallbackProvider`]:item?.provider ?? "",[`${kind}FallbackModel`]:item?.model ?? "",
        })}/>
    </div>}
    {!image && fallback && <FallbackNotice/>}
  </div>;
}

export function ChatSettings(props: ModelProps & {openReview:()=>void;refreshModels:()=>void}) {
  const {settings, update, disabled} = props;
  const reviewer=props.catalog.find(item=>item.provider===settings.reviewProvider && item.model===settings.reviewModel);
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("チャット")}</legend>
    <SettingsSection title={translate("手動タスクのモデル")}>
      <div data-setting="agents.taskModel">
        <ModelField label={translate("手動タスクのモデル")} empty={translate("未選択")} choices={props.catalog}
          value={settings.taskModel ? {provider:settings.taskProvider,model:settings.taskModel} : undefined}
          onChange={item=>update({taskProvider:item?.provider ?? "",taskModel:item?.model ?? ""})}/>
      </div>
    </SettingsSection>
    <SettingsSection title={translate("自動取り込み")}>
      <div data-setting="agents.intakeModel" className="automation-model">
        <div data-setting="agents.intakeEffort">
          <BotModel label={translate("取り込みのモデル")} value={intakeChoice(settings)}
            models={{catalog:props.catalog.filter(item=>harnessName(item)==="Pi"),error:"",retry:props.refreshModels}}
            empty={translate("未選択")} reset={translate("取り込みのモデルを解除")}
            choose={item=>update({intakeProvider:item?.provider ?? "",intakeModel:item?.model ?? "",intakeThinking:item?.thinking ?? ""})}/>
        </div>
        <small>{translate("すべての Bot の取り込みに次回から適用されます。未選択の間は取り込みを停止します。")}</small>
      </div>
    </SettingsSection>
    <SettingsSection title={translate("AI 審査")}>
      <SettingRow title={translate("AI 審査モデル")} description={reviewer ? modelDisplayName(reviewer) :
        translate(settings.reviewModel ? "利用不可" : "使わない（毎回手動で確認）")}>
        <button type="button" aria-haspopup="dialog" onClick={props.openReview}>{translate("審査の設定")}</button>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={translate("送信")}>
      <SettingRow title={translate("実行中の追加送信")} setting="agents.deliveryMode"
        description={translate("Return で送信、Shift + Return で改行。⌘ を押している間は反対の方式になります。コマンドと新しいセッションは順番に送ります。")}>
        <select value={settings.followUp} onChange={event=>update({followUp:event.target.value as AIPreferences["followUp"]})}>
          <option value="queue">{translate("Queue · 回答の後に送る")}</option>
          <option value="steer">{translate("Steer · 今の回答に追加指示")}</option>
        </select>
      </SettingRow>
      <SettingRow title={translate("クラッシュのあとにチャットを続ける")} setting="agents.continueAfterRestart"
        description={translate("次の起動時に、元の入力と送信先を確認できた質問を同じモデルに再送します。停止した質問や承認待ちの操作は再開しません。")}>
        <input type="checkbox" role="switch" checked={settings.continueAfterRestart} onChange={event=>update({continueAfterRestart:event.target.checked})}/>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={translate("カスタム指示")}>
      <SettingRow title={translate("チャットのカスタム指示")} setting="agents.customInstructions" stacked>
        <textarea value={settings.instructions} onChange={event => update({instructions: event.target.value})}/>
      </SettingRow>
      <SettingRow title={translate("要約生成にも適用する")} setting="summary.customInstructions">
        <input type="checkbox" role="switch" checked={settings.applyToSummary} onChange={event => update({applyToSummary: event.target.checked})}/>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}

type DriveClient=RequestClient<Pick<SummaryExportRequests,"summaryDriveAccount"|"cancelSummaryDriveLogin">>;

function SummaryDriveSettings({api,email,save}:{api:DriveClient;email:string;save:(account:string)=>void}) {
  const [account,setAccount]=useState("");
  const [error,setError]=useState("");
  const [pending,setPending]=useState<"check"|"login"|null>("check");
  const signingIn=useRef(false);
  const request=useRef(0);
  async function check(login=false) {
    const id=++request.current;
    signingIn.current=login;
    setPending(login ? "login" : "check");
    setError("");
    setAccount("");
    try {
      // Leave time for the host to cancel the picker or gcloud and return the error.
      const address=await api.summaryDriveAccount(login ? {loginUntil:Date.now()+viewRequestTimeoutMs-1_000} : {});
      if (id===request.current) setAccount(address);
    } catch (reason) {
      if (id===request.current) setError(requestError(reason));
    } finally {
      if (id===request.current) {signingIn.current=false;setPending(null);}
    }
  }
  useEffect(()=>{
    void check();
    return ()=>{
      request.current++;
      if (signingIn.current) void api.cancelSummaryDriveLogin({}).catch(()=>{});
    };
  },[api]);
  async function cancel() {
    request.current++;
    signingIn.current=false;
    try { await api.cancelSummaryDriveLogin({}); }
    catch (reason) { setError(requestError(reason)); }
    setPending(null);
  }
  const mismatch=!!email && !!account && account!==email;
  return <SettingsSection title="Google Drive">
    <SettingRow setting="summary.autoDrive" title={translate("要約の生成後に Google Drive に自動保存")}
      description={<>{translate("要約を生成するたびに、本文と埋め込み画像、確定した文字起こし全文を新しい Google ドキュメントに保存します。メモは含みません。")}<br/>{translate("録音・文字起こし・手動生成（再生成を含む）・一括生成の開始前にオンにしてください。オフにすると送信待ちの処理は取り消され、オンに戻しても開始済みの処理には適用されません。")}</>}>
      <input type="checkbox" role="switch" checked={!!email} disabled={!email && !account}
        onChange={event=>save(event.target.checked ? account : "")}/>
    </SettingRow>
    <div className="setting-row" aria-live="polite">
      {(email || account) && <strong>{translate("保存先は {0} のマイドライブです。",email || account)}</strong>}
      {mismatch && <small>{translate("現在の認証先は {0} です。自動保存を停止しています。保存先を変えるには一度オフにしてからオンにしてください。",account)}</small>}
      {error && <small>{error}</small>}
      {pending ? <div className="actions">{translate(pending==="login" ? "gcloud で認証中です。" : "確認中…")}
        {pending==="login" && <button type="button" onClick={cancel}>{translate("キャンセル")}</button>}
      </div> : <>
        {(!account || mismatch) && <small>{translate("Google Cloud で Drive API と Docs API を有効にし、デスクトップ アプリ用の OAuth クライアントを作成してください。「gcloud で認証」でダウンロードした JSON を選ぶと、ブラウザでの認証後にこの Mac の共通の ADC が更新され、ほかのツールにも影響します。")}</small>}
        <div className="actions">
          {(!account || mismatch) && <button type="button" onClick={()=>check(true)}>{translate("gcloud で認証")}</button>}
          <button type="button" onClick={()=>check()}>{translate("再確認")}</button>
        </div>
      </>}
    </div>
  </SettingsSection>;
}

export function SummarySettings(props:ModelProps & {api:DriveClient;saveDrive:(email:string)=>void}) {
  const {settings,update,disabled}=props;
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("要約")}</legend>
    {!props.catalog.length && <small>{translate("「AI アカウント」で接続先を設定してください。")}</small>}
    <SettingsSection title={translate("モデル")}><ModelGroup {...props} kind="summary"/></SettingsSection>
    <SettingsSection title={translate("スタイルと指示")}
      description={translate("生成時にはプロフィール、会議名・参加者・文字起こし・メモ・要約・対象画像の説明・指示を選択したモデルに送信します。チャットや Canvas では Canvas や会話履歴も使用します。")}>
      <SettingRow title={translate("要約スタイル")} description={translate(summaryStyleDescriptions[settings.detail])} setting="summary.style">
        <SummaryStyleSelect value={settings.detail} change={detail => detail && update({detail})}/>
      </SettingRow>
      <SettingRow title={translate("要約の指示")} stacked
        description={translate("講演・イベントでは会議向けの初期指示を使いません。編集した指示は全スタイルに反映します。")}>
        <textarea required value={settings.summaryPrompt} onChange={event => update({summaryPrompt: event.target.value})}/>
      </SettingRow>
      <SettingRow title={translate("文字起こし後に自動で要約する")} setting="summary.afterTranscription">
        <input type="checkbox" role="switch" disabled={!settings.summaryModel} checked={settings.autoSummary} onChange={event => update({autoSummary: event.target.checked})}/>
      </SettingRow>
    </SettingsSection>
    <SummaryDriveSettings api={props.api} email={settings.summaryDriveEmail} save={props.saveDrive}/>
  </fieldset>;
}

export function VisionSettings(props:ModelProps) {
  const {settings,update,disabled}=props;
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("画像認識")}</legend>
    <small>{translate("スクリーンショットはこの Mac 上で Apple Vision を使って文字認識します。AI による説明の生成は停止中です。")}</small>
    <SettingsSection>
      <ModelGroup {...props} kind="image"/>
      <SettingRow title={translate("次回から録音開始時にライブ Canvas を開始")} setting="meetings.liveCanvas"
        description={translate("初版を保存し、確定発話・撮影画像・現在の Canvas を画像認識モデルに自動送信します。録音中でも送信を停止できます。")}>
        <input type="checkbox" role="switch" disabled={!settings.imageModel} checked={settings.liveCanvas} onChange={event => update({liveCanvas: event.target.checked})}/>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}

export function WorkspaceSettings({settings,update,disabled}:Props) {
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("ワークスペース")}</legend>
    <SettingsSection>
      <SettingRow title={translate("回答言語")} setting="workspace.outputLanguage">
        <input required value={settings.language} onChange={event => update({language: event.target.value})}/>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}

export function ProfileSettings({settings, update, disabled, switchProfile}: Props & {switchProfile?: (source: "file" | "managed") => void}) {
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("プロフィール")}</legend>
    <SettingsSection description={translate("切り替えはすぐに保存されます。ファイルを選ぶと、編集中の自己紹介を保存してから切り替えます。生成ごとに UTF-8 の全文を参照し、読めない場合は自己紹介なしで続けます。")}>
      {settings.profilePath
        ? <SettingRow title={translate("プロフィール（読み取り専用）")} setting="agents.profilePath" stacked><input readOnly value={settings.profilePath}/></SettingRow>
        : <SettingRow title={translate("プロフィール（AI に伝える自己紹介）")} setting="agents.profilePath" stacked>
          <textarea value={settings.profile} onChange={event => update({profile: event.target.value})}/>
        </SettingRow>}
      <div className="actions">
        {settings.profilePath && <button type="button" disabled={!switchProfile} onClick={() => switchProfile?.("managed")}>{translate("アプリに保存したプロフィールに戻す")}</button>}
        <button type="button" disabled={!switchProfile} onClick={() => switchProfile?.("file")}>{settings.profilePath ? translate("参照ファイルを変更") : translate("外部テキストファイルを使う")}…</button>
      </div>
    </SettingsSection>
  </fieldset>;
}
