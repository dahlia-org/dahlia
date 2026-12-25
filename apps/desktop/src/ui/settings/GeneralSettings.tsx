import { translate } from "../language";
import { DisplayLanguage } from "./AppearanceSettings";
import type { Preferences } from "../../contract/preferences";
import { MeetingNotifications } from "./MeetingNotifications";
import { SettingRow, SettingsSection } from "./SettingRow";

type Props = {settings:Preferences; update:(patch:Partial<Preferences>)=>void; disabled:boolean};

export function GeneralSettings({settings,update,disabled}:Props) {
  return <fieldset className="details" disabled={disabled}>
    <legend>{translate("一般")}</legend>
    <SettingsSection><DisplayLanguage settings={settings} update={update}/></SettingsSection>
    <MeetingNotifications settings={settings} update={update}/>
    <SettingsSection>
      <SettingRow title={translate("文字起こし成功後の音声保存期間")} setting="general.audioRetention">
        <select value={settings.retentionDays} onChange={event=>update({retentionDays:Number(event.target.value)})}>
          {[1,3,7,14,0].map(days=><option key={days} value={days}>{days ? translate(days === 1 ? "1日間" : "{0}日間", days) : translate("無期限")}</option>)}
        </select>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}
