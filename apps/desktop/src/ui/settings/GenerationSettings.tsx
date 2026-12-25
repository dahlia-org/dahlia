import { harnessName } from "../../contract/provider";
import { translate } from "../language";
import { Info } from "lucide-react";
import type { Gateway } from "../../contract/gateway";
import type { Model } from "../../contract/provider";
import { imagePlan, sameModel, summaryPlan, type GenerationKind } from "../../contract/generation-models";
import type { AIPreferences } from "../../contract/ai-preferences";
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

type TriageOptions = {accounts:Gateway[];change:(host:string)=>void;connecting:boolean};

function ReviewTriage({accounts,host,change,connecting}:TriageOptions & {host:string}) {
  const available=accounts.some(item=>item.host===host);
  return <div data-setting="agents.autoReviewTriage" className="review-triage">
    <label>{translate("OpenJev 事前審査")}
      <select value={host} disabled={connecting || (!host && !accounts.length)} onChange={event=>change(event.target.value)} aria-describedby="triage-scope">
        <option value="">{translate("オフ")}</option>
        {host && !available && <option value={host} disabled>{host} · {translate("利用不可")}</option>}
        {accounts.map(account=><option key={account.host} value={account.host}>{account.host}</option>)}
      </select>
    </label>
    <small id="triage-scope">{!host && !accounts.length ? translate("「プロバイダー」で Databricks に接続すると選択できます。") :
      translate("AI 審査モデルの選択が必要です。メッセージと予定操作を選んだ接続先に送り、日常的な操作では通常の審査を省略します。")}</small>
    <details><summary><Info size={14} aria-hidden/>{translate("送信内容と判定方法")}</summary>
      <small>{translate("OpenJev に送るのは、入力したメッセージ、作業フォルダの場所、予定操作です。確信度 0.85 未満や判定失敗時は通常の AI 審査に戻ります。操作を拒否した後は、その実行が終わるまで事前審査を使いません。")}</small>
    </details>
  </div>;
}

export function ChatSettings(props: ModelProps & {triage:TriageOptions}) {
  const {settings, update, disabled} = props;
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("チャット")}</legend>
    <SettingsSection title={translate("手動タスクのモデル")}>
      <div data-setting="agents.taskModel">
        <ModelField label={translate("手動タスクのモデル")} empty={translate("未選択")} choices={props.catalog}
          value={settings.taskModel ? {provider:settings.taskProvider,model:settings.taskModel} : undefined}
          onChange={item=>update({taskProvider:item?.provider ?? "",taskModel:item?.model ?? ""})}/>
      </div>
    </SettingsSection>
    <SettingsSection title={translate("AI 審査")}>
      <div data-setting="agents.autoReviewModel">
        <ModelField label={translate("AI 審査モデル")} empty={translate("使わない（毎回手動で確認）")} choices={props.catalog.filter(item=>harnessName(item)==="Pi")}
          value={settings.reviewModel ? {provider:settings.reviewProvider,model:settings.reviewModel} : undefined}
          onChange={item=>update({reviewProvider:item?.provider ?? "",reviewModel:item?.model ?? ""})}/>
        <small>{translate(settings.reviewModel ? "通常の AI 審査では、履歴と操作内容をこのモデルに追加送信します。利用できない場合は手動で確認します。"
          : "モデルを選ぶまで、AI 審査の会話でも操作を毎回手動で確認します。")}</small>
      </div>
      <ReviewTriage host={settings.triageHost} {...props.triage}/>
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

export function SummarySettings(props:ModelProps) {
  const {settings,update,disabled}=props;
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("要約")}</legend>
    {!props.catalog.length && <small>{translate("「プロバイダー」で接続先を設定してください。")}</small>}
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
