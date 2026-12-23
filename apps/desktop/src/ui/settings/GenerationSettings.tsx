import { translate } from "../language";
import { Info } from "lucide-react";
import type { Gateway } from "../../contract/gateway";
import type { Model } from "../../contract/provider";
import { imagePlan, sameModel, summaryPlan, type GenerationKind } from "../../contract/generation-models";
import type { AIPreferences } from "../../contract/ai-preferences";
import { DefaultSummaryStyle } from "../GenerationOptions";
import { ModelField } from "../ModelField";
import { FallbackNotice } from "../FallbackNotice";
import { ReasoningField } from "../ReasoningField";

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
  const defaultName = settings.model ? `${translate("チャットと同じ")} · ${settings.provider} / ${settings.model}` : translate("チャットと同じ");
  return <div className="generation-models">
    <div data-setting={image ? "summary.imageModel" : "summary.model"}>
      <ModelField label={image ? translate("画像認識モデル") : translate("要約モデル")} choices={choices}
        empty={image ? translate("オフ") : defaultName} value={settings[`${kind}Model`] ? primary : undefined}
        onChange={item=>update({[`${kind}Provider`]:item?.provider ?? "",[`${kind}Model`]:item?.model ?? ""})}/>
    </div>
    {!image && <ReasoningField setting="summary.reasoningEffort" levels={levels} value={settings.summaryThinking}
      change={level=>update({summaryThinking:level ?? ""})}/>}
    <div data-setting={image ? "summary.imageFallbackModel" : "summary.fallbackModel"}>
      <ModelField label={image ? translate("画像認識の代替モデル") : translate("要約の代替モデル")} value={fallback} choices={alternatives}
        disabled={!primary.model} empty={translate("使わない")} onChange={item=>update({
          [`${kind}FallbackProvider`]:item?.provider ?? "",[`${kind}FallbackModel`]:item?.model ?? "",
        })}/>
    </div>
    {fallback && <FallbackNotice kind={kind}/>}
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
      translate("選択するとすぐに反映されます。メッセージと予定操作を選んだ接続先に送り、日常的な操作では通常の審査を省略します。")}</small>
    <details><summary><Info size={14} aria-hidden/>{translate("送信内容と判定方法")}</summary>
      <small>{translate("OpenJev に送るのは、入力したメッセージ、作業フォルダの場所、予定操作です。確信度 0.85 未満や判定失敗時は通常の AI 審査に戻ります。操作を拒否した後は、その実行が終わるまで事前審査を使いません。")}</small>
    </details>
  </div>;
}

export function ChatSettings(props: ModelProps & {triage:TriageOptions}) {
  const {settings, update, disabled} = props;
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("チャット")}</legend>
    <div data-setting="agents.autoReviewModel">
      <ModelField label={translate("AI 審査モデル")} empty={translate("チャットと同じ")} choices={props.catalog}
        value={settings.reviewModel ? {provider:settings.reviewProvider,model:settings.reviewModel} : undefined}
        onChange={item=>update({reviewProvider:item?.provider ?? "",reviewModel:item?.model ?? ""})}/>
      <small>{translate("通常の AI 審査では、履歴と操作内容をこのモデルに追加送信します。利用できない場合は手動で確認します。")}</small>
    </div>
    <ReviewTriage host={settings.triageHost} {...props.triage}/>
    <div>
      <label data-setting="agents.deliveryMode">{translate("実行中の追加送信")}<select value={settings.followUp} onChange={event=>update({followUp:event.target.value as AIPreferences["followUp"]})}>
        <option value="queue">{translate("Queue · 回答の後に送る")}</option>
        <option value="steer">{translate("Steer · 今の回答に追加指示")}</option>
      </select></label>
      <small>{translate("Return で送信、Shift + Return で改行。⌘ を押している間は反対の方式になります。コマンドと新しいセッションは順番に送ります。")}</small>
    </div>
    <div data-setting="agents.continueAfterRestart">
      <label><input type="checkbox" checked={settings.continueAfterRestart} onChange={event=>update({continueAfterRestart:event.target.checked})}/>{translate("クラッシュのあとにチャットを続ける")}</label>
      <small>{translate("次の起動時に、元の入力と送信先を確認できた質問を同じモデルに再送します。停止した質問や承認待ちの操作は再開しません。")}</small>
    </div>
    <label data-setting="agents.customInstructions">{translate("チャットのカスタム指示")}<textarea value={settings.instructions} onChange={event => update({instructions: event.target.value})}/></label>
    <label data-setting="summary.customInstructions"><input type="checkbox" checked={settings.applyToSummary} onChange={event => update({applyToSummary: event.target.checked})}/>{translate("要約生成にも適用する")}</label>
  </fieldset>;
}

export function SummarySettings(props:ModelProps) {
  const {settings,update,disabled}=props;
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("要約")}</legend>
    {!props.catalog.length && <small>{translate("「プロバイダー」で Pi を準備すると、モデルを選択できます。")}</small>}
    <ModelGroup {...props} kind="summary"/>
    <DefaultSummaryStyle value={settings.detail} change={detail => update({detail})}/>
    <div>
      <label>{translate("要約の指示")}<textarea required value={settings.summaryPrompt} onChange={event => update({summaryPrompt: event.target.value})}/></label>
      <small>{translate("講演・イベントでは会議向けの初期指示を使いません。編集した指示は全スタイルに反映します。")}</small>
    </div>
    <p>{translate("生成時にはプロフィール、会議名・参加者・文字起こし・メモ・要約・対象画像の説明・指示を選択したモデルに送信します。チャットや Canvas では Canvas や会話履歴も使用します。")}</p>
    <label data-setting="summary.afterTranscription"><input type="checkbox" checked={settings.autoSummary} onChange={event => update({autoSummary: event.target.checked})}/>{translate("文字起こし後に自動で要約する")}</label>
  </fieldset>;
}

export function VisionSettings(props:ModelProps) {
  const {settings,update,disabled}=props;
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("画像認識")}</legend>
    <ModelGroup {...props} kind="image"/>
    <div className="capture-consent" data-setting="meetings.analyzeCaptures">
      <label><input type="checkbox" name="analyzeCaptures" disabled={!settings.imageModel} checked={settings.analyzeCaptures}
        onChange={event=>update({analyzeCaptures:event.target.checked})}/>{translate("撮影後に画像を自動解析")}</label>
      <small>{translate("Mac での文字認識は常に行います。オンにすると、保存後に新しく撮影した画像だけを自動送信し、説明と追加の文字を検索に使います。")}</small>
      {settings.analyzeCaptures && <div className="capture-destination">
        <strong>{settings.imageProvider} / {settings.imageModel}</strong>
        {settings.imageFallbackModel && <span>{translate("代替：{0} / {1}",settings.imageFallbackProvider,settings.imageFallbackModel)}</span>}
        <small>{translate("手動・自動撮影の両方が対象です。切り抜きがない場合は画像全体を送ります。失敗時は最大 5 回まで試行します。オフにすると待機中の送信も停止します。")}</small>
      </div>}
    </div>
    <label data-setting="summary.imageAnalysis"><input type="checkbox" disabled={!settings.imageModel} checked={settings.summaryImages} onChange={event => update({summaryImages: event.target.checked})}/>{translate("要約生成時に画像を解析する")}</label>
    <small>{translate("非表示と説明済みを除き、切り抜き後の画像を最大 8 枚、画像認識モデルに送ります。個別の要約では送信前に画像を選べます。自動・一括要約は確認せず送信します。要約モデルには説明だけを渡します。")}</small>
    <label data-setting="meetings.liveCanvas"><input type="checkbox" disabled={!settings.imageModel} checked={settings.liveCanvas} onChange={event => update({liveCanvas: event.target.checked})}/>{translate("次回から録音開始時にライブ Canvas を開始")}</label>
    <small>{translate("初版を保存し、確定発話・撮影画像・現在の Canvas を画像認識モデルに自動送信します。録音中でも送信を停止できます。")}</small>
  </fieldset>;
}

export function WorkspaceSettings({settings,update,disabled}:Props) {
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("ワークスペース")}</legend>
    <label data-setting="workspace.outputLanguage">{translate("回答言語")}<input required value={settings.language} onChange={event => update({language: event.target.value})}/></label>
  </fieldset>;
}

export function ProfileSettings({settings, update, disabled, switchProfile}: Props & {switchProfile: (source: "file" | "managed") => void}) {
  return <fieldset disabled={disabled} className="details">
    <legend>{translate("プロフィール")}</legend>
    {settings.profilePath ? <>
      <label data-setting="agents.profilePath">{translate("プロフィール（読み取り専用）")}<input readOnly value={settings.profilePath}/></label>
      <button type="button" onClick={() => switchProfile("managed")}>{translate("アプリに保存したプロフィールに戻す")}</button>
    </> : <label data-setting="agents.profilePath">{translate("プロフィール（AI に伝える自己紹介）")}<textarea value={settings.profile} onChange={event => update({profile: event.target.value})}/></label>}
    <button type="button" onClick={() => switchProfile("file")}>{settings.profilePath ? translate("参照ファイルを変更") : translate("外部テキストファイルを使う")}…</button>
    <small>{translate("切り替えはすぐに保存されます。ファイルを選ぶと、編集中の自己紹介を保存してから切り替えます。生成ごとに UTF-8 の全文を参照し、読めない場合は自己紹介なしで続けます。")}</small>
  </fieldset>;
}
