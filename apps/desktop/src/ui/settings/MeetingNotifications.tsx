import { Bell, PanelBottomOpen } from "lucide-react";
import type { MeetingNotificationSettings } from "../../contract/meeting-notification";
import { translate } from "../language";
import { SettingRow, SettingsSection } from "./SettingRow";

type Props = {settings:MeetingNotificationSettings; update:(change:Partial<MeetingNotificationSettings>)=>void};

export function MeetingNotifications({settings,update}: Props) {
  const {meetingDetection,notifyCall,calendar,reminders} = settings;
  return <SettingsSection title={translate("会議の通知")}>
    <SettingRow title={translate("会議の開始を通知")} setting="meetings.meetingDetection">
      <input type="checkbox" role="switch" checked={meetingDetection} onChange={event=>update({meetingDetection:event.target.checked})}/>
    </SettingRow>
    <div className="notice-sources">
      <SettingRow title={translate("通話アプリやブラウザがマイクを使い始めたら通知")} setting="meetings.microphoneNotifications">
        <input type="checkbox" role="switch" disabled={!meetingDetection} checked={notifyCall} onChange={event=>update({notifyCall:event.target.checked})}/>
      </SettingRow>
      <SettingRow title={translate("カレンダーの予定の開始 1 分前に通知")} setting="meetings.calendarNotifications">
        <input type="checkbox" role="switch" disabled={!meetingDetection || !calendar} checked={reminders} onChange={event=>update({reminders:event.target.checked})}/>
      </SettingRow>
      {!meetingDetection ? <small role="status">{translate("通知を一時停止中です。録音の予約と自動停止には影響しません。")}</small>
        : !calendar ? <small>{translate("予定の通知には「カレンダー」で予定の表示をオンにしてください。")}</small>
        : !notifyCall && !reminders && <small role="status">{translate("通知を受け取るには、通知元を選んでください。")}</small>}
    </div>
    <NotificationStyle settings={settings} update={update}/>
  </SettingsSection>;
}

function NotificationStyle({settings,update}: Props) {
  const popup = settings.notificationPresentation === "prominentPopup";
  return <div className="notice-style" data-setting="meetings.notificationPresentation">
    <b>{translate("会議の通知方法")}</b>
    <div role="group" aria-label={translate("会議の通知方法")}>
      <button type="button" aria-pressed={!popup} onClick={()=>update({notificationPresentation:"systemNotification"})}>
        <Bell/>{translate("macOS の通知")}</button>
      <button type="button" aria-pressed={popup} onClick={()=>update({notificationPresentation:"prominentPopup"})}>
        <PanelBottomOpen/>{translate("操作できるポップアップ")}</button>
    </div>
    <small>{translate(popup ? "通話の検知と予定の通知を画面右下に表示し、そこから参加や録音ができます。画面共有に予定名が映る場合があります。"
      : "通話の検知と予定の通知に macOS を使います。予定名は表示しません。")}</small>
  </div>;
}
