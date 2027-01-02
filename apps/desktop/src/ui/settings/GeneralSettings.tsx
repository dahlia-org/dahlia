import { createTranslator } from "../language";
import { DisplayLanguage } from "./AppearanceSettings";
import type { Preferences } from "../../contract/preferences";
import { MeetingNotifications } from "./MeetingNotifications";
import { SettingRow, SettingsSection } from "./SettingRow";

type Props = {settings:Preferences; update:(patch:Partial<Preferences>)=>void; disabled:boolean};

export function GeneralSettings(props:Props) {
  const t=createTranslator();
  const {update}=props;
  return <fieldset class="details" disabled={props.disabled}>
    <legend>{t("一般")}</legend>
    <SettingsSection><DisplayLanguage settings={props.settings} update={update}/></SettingsSection>
    <MeetingNotifications settings={props.settings} update={update}/>
    <SettingsSection>
      <SettingRow title={t("文字起こし成功後の音声保存期間")} setting="general.audioRetention">
        <select onChange={event=>update({retentionDays:Number(event.currentTarget.value)})}>
          {[1,3,7,14,0].map(days=><option value={days} selected={props.settings.retentionDays===days}>{days ? t(days === 1 ? "1日間" : "{0}日間", days) : t("無期限")}</option>)}
        </select>
      </SettingRow>
    </SettingsSection>
  </fieldset>;
}
