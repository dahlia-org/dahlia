import { createMemo } from "solid-js";
import { intakeChoice, type AIPreferences } from "../../contract/ai-preferences";
import { harnessName } from "../../contract/provider";
import { createTranslator } from "../language";
import { modelDisplayName } from "../model-name";
import { ModelField, type ModelProps } from "./GenerationSettings";
import { SettingRow, SettingsSection } from "./SettingRow";

export function ChatSettings(props:ModelProps & {openReview:()=>void}) {
  const t=createTranslator();
  const {update}=props;
  const reviewer=createMemo(()=>props.catalog.find(item=>item.provider===props.settings.reviewProvider && item.model===props.settings.reviewModel));
  return <fieldset disabled={props.disabled} class="details">
    <legend>{t("チャット")}</legend>
    <SettingsSection title={t("手動タスクのモデル")}>
      <ModelField setting="agents.taskModel" label={t("手動タスクのモデル")} empty={t("未選択")} choices={props.catalog}
        value={props.settings.taskModel ? {provider:props.settings.taskProvider,model:props.settings.taskModel} : undefined}
        choose={item=>update({taskProvider:item?.provider ?? "",taskModel:item?.model ?? ""})}/>
    </SettingsSection>
    <SettingsSection title={t("自動取り込み")}>
      <ModelField setting="agents.intakeModel" label={t("取り込みのモデル")} empty={t("未選択")}
        choices={props.catalog.filter(item=>harnessName(item)==="Pi")} value={intakeChoice(props.settings) ?? undefined}
        choose={item=>update({intakeProvider:item?.provider ?? "",intakeModel:item?.model ?? ""})}
        effort="intakeThinking" change={intakeThinking=>update({intakeThinking})}/>
      <small>{t("すべての Bot の取り込みに次回から適用されます。未選択の間は取り込みを停止します。")}</small>
    </SettingsSection>
    <SettingsSection title={t("AI 審査")}>
      <SettingRow title={t("AI 審査モデル")} setting="agents.autoReviewModel" description={reviewer() ? modelDisplayName(reviewer()!) :
        t(props.settings.reviewModel ? "利用不可" : "使わない（毎回手動で確認）")}>
        <button type="button" aria-haspopup="dialog" aria-describedby="agents.autoReviewModel" onClick={props.openReview}>{t("審査の設定")}</button>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={t("送信")}>
      <SettingRow title={t("実行中の追加送信")} setting="agents.deliveryMode"
        description={t("Return で送信、Shift + Return で改行。⌘ を押している間は反対の方式になります。コマンドと新しいセッションは順番に送ります。")}>
        <select aria-describedby="agents.deliveryMode" value={props.settings.followUp} onChange={event=>update({followUp:event.currentTarget.value as AIPreferences["followUp"]})}>
          <option value="queue">{t("Queue · 回答の後に送る")}</option>
          <option value="steer">{t("Steer · 今の回答に追加指示")}</option>
        </select>
      </SettingRow>
      <SettingRow title={t("クラッシュのあとにチャットを続ける")} setting="agents.continueAfterRestart"
        description={t("次の起動時に、元の入力と送信先を確認できた質問を同じモデルに再送します。停止した質問や承認待ちの操作は再開しません。")}>
        <input type="checkbox" role="switch" aria-describedby="agents.continueAfterRestart" checked={props.settings.continueAfterRestart} onChange={event=>update({continueAfterRestart:event.currentTarget.checked})}/>
      </SettingRow>
    </SettingsSection>
    <SettingsSection title={t("カスタム指示")}>
      <SettingRow title={t("チャットのカスタム指示")} setting="agents.customInstructions" stacked>
        <textarea value={props.settings.instructions} onInput={event => update({instructions: event.currentTarget.value})}/>
      </SettingRow>
      <SettingRow title={t("要約生成にも適用する")} setting="summary.customInstructions">
        <input type="checkbox" role="switch" checked={props.settings.applyToSummary} onChange={event => update({applyToSummary: event.currentTarget.checked})}/>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}
