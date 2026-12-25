import { MessageCircle, Moon } from "lucide-react";
import { allowsMemoryReview, type AIPreferences, type MemoryPreferences } from "../../contract/ai-preferences";
import type { MemoryStatus } from "../../contract/assistant";
import type { ModelOption } from "../../contract/model-visibility";
import { translate } from "../language";
import { ModelField } from "../ModelField";
import { type MemorySource, useMemoryStatus } from "../useMemoryStatus";
import { SettingRow, SettingsSection } from "./SettingRow";
import "./memory.css";

type Props = MemorySource & {
  settings:AIPreferences; update:(patch:Partial<AIPreferences>)=>void; disabled:boolean; catalog:ModelOption[];
};

function MemoryScope({agents,settings}:Pick<MemoryStatus,"agents"> & {settings:MemoryPreferences}) {
  if (!agents.length) return <small>{translate("対象の Agent はいません。")}</small>;
  return <SettingsSection title={translate("保存後の共有範囲")}>
    <ul className="memory-scope" aria-live="polite">
      {agents.map(agent=>{
        const review=allowsMemoryReview(settings) && agent.dreaming;
        const Icon=review && !agent.paused ? Moon : MessageCircle;
        const label=!review ? translate("対話のみ") : agent.paused ? translate("対話のみ · 自動実行を停止中") : translate("対話と自動整理");
        return <li key={agent.id}><bdi>{agent.name}</bdi><span><Icon aria-hidden="true"/>{label}</span></li>;
      })}
    </ul>
  </SettingsSection>;
}

export function MemorySettings({api,changes,settings,update,disabled,catalog}:Props) {
  const {status,error,retry}=useMemoryStatus({api,changes});
  const review=allowsMemoryReview(settings);
  return <fieldset disabled={disabled} className="details memory-settings">
    <legend>{translate("メモリー")}</legend>
    <small>{translate("Agent とのチャットでは、毎回その Agent の MEMORY.md の先頭200行を参照情報としてモデルに送ります。")}</small>
    <SettingsSection>
      <SettingRow title={translate("メモリーの自動整理（Dreaming）")} setting="agents.memoryReview" description={review
        ? translate("毎日 4 時以降の待機中に、新しい対話とメモリーを整理用のモデルに送ります。自動実行と自動整理の両方を許可した Agent が対象です。")
        : translate("整理待ちの対話と、停止中の対話は、再開しても自動整理に使いません。")}>
        <input type="checkbox" role="switch" checked={review} onChange={event=>update({memoryReview:event.target.checked})}/>
      </SettingRow>
      <fieldset disabled={!review} className="generation-models memory-model">
        <div data-setting="agents.memoryModel"><ModelField choices={catalog} label={translate("メモリーの自動整理")} empty={translate("未選択")}
          value={{provider:settings.dreamProvider,model:settings.dreamModel}}
          onChange={item=>update({dreamProvider:item?.provider ?? "",dreamModel:item?.model ?? ""})}/>
          {!settings.dreamModel && <small>{translate("モデルを選ぶと自動整理を始めます。")}</small>}</div>
        <label data-setting="agents.memoryEffort">{translate("メモリーの自動整理の推論強度")}<select value={settings.dreamThinking}
          onChange={event=>update({dreamThinking:event.target.value==="low" ? "low" : "medium"})}>
          <option value="low">{translate("低")}</option><option value="medium">{translate("中")}</option>
        </select></label>
      </fieldset>
    </SettingsSection>
    {error ? <small role="alert">{error} <button type="button" onClick={retry}>{translate("再試行")}</button></small>
      : status ? <MemoryScope agents={status.agents} settings={settings}/> : <small>{translate("読み込み中…")}</small>}
  </fieldset>;
}
