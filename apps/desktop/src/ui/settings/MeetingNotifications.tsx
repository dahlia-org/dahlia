import { Bell, PanelBottomOpen } from "@lucide/solid";
import type { MeetingNotificationSettings } from "../../contract/meeting-notification";
import { createTranslator } from "../language";
import { SettingRow, SettingsSection } from "./SettingRow";

type Props = {settings:MeetingNotificationSettings; update:(change:Partial<MeetingNotificationSettings>)=>void};

export function MeetingNotifications(props:Props) {
  const t=createTranslator();
  const {update}=props;
  return <SettingsSection title={t("会議の通知")}>
    <SettingRow title={t("会議の開始を通知")} setting="meetings.meetingDetection">
      <input type="checkbox" role="switch" checked={props.settings.meetingDetection} onChange={event=>update({meetingDetection:event.currentTarget.checked})}/>
    </SettingRow>
    <div class="notice-sources">
      <SettingRow title={t("通話アプリやブラウザがマイクを使い始めたら通知")} setting="meetings.microphoneNotifications">
        <input type="checkbox" role="switch" disabled={!props.settings.meetingDetection} checked={props.settings.notifyCall} onChange={event=>update({notifyCall:event.currentTarget.checked})}/>
      </SettingRow>
      <SettingRow title={t("カレンダーの予定の開始 1 分前に通知")} setting="meetings.calendarNotifications">
        <input type="checkbox" role="switch" disabled={!props.settings.meetingDetection || !props.settings.calendar} checked={props.settings.reminders} onChange={event=>update({reminders:event.currentTarget.checked})}/>
      </SettingRow>
      {!props.settings.meetingDetection ? <small role="status">{t("通知を一時停止中です。録音の予約と自動停止には影響しません。")}</small>
        : !props.settings.calendar ? <small>{t("予定の通知には「カレンダー」で予定の表示をオンにしてください。")}</small>
        : !props.settings.notifyCall && !props.settings.reminders && <small role="status">{t("通知を受け取るには、通知元を選んでください。")}</small>}
    </div>
    <NotificationStyle settings={props.settings} update={update}/>
  </SettingsSection>;
}

function NotificationStyle(props:Props) {
  const t=createTranslator();
  const {update}=props;
  const popup = ()=>props.settings.notificationPresentation === "prominentPopup";
  return <div class="notice-style" data-setting="meetings.notificationPresentation">
    <b>{t("会議の通知方法")}</b>
    <div role="group" aria-label={t("会議の通知方法")}>
      <button type="button" aria-pressed={popup() ? "false" : "true"} onClick={()=>update({notificationPresentation:"systemNotification"})}>
        <Bell/>{t("macOS の通知")}</button>
      <button type="button" aria-pressed={popup() ? "true" : "false"} onClick={()=>update({notificationPresentation:"prominentPopup"})}>
        <PanelBottomOpen/>{t("操作できるポップアップ")}</button>
    </div>
    <small>{t(popup() ? "通話の検知と予定の通知を画面右下に表示し、そこから参加や録音ができます。画面共有に予定名が映る場合があります。"
      : "通話の検知と予定の通知に macOS を使います。予定名は表示しません。")}</small>
  </div>;
}
