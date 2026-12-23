import { Bell, PanelBottomOpen } from "lucide-react";
import type { MeetingNotificationSettings } from "../../contract/meeting-notification";
import { translate } from "../language";

type Props = {settings:MeetingNotificationSettings; update:(change:Partial<MeetingNotificationSettings>)=>void};

export function MeetingNotifications({settings,update}: Props) {
  const {meetingDetection,notifyCall,calendar,reminders} = settings;
  return <div className="meeting-notifications" role="group" aria-label={translate("会議の開始を通知")}>
    <label data-setting="meetings.meetingDetection"><input type="checkbox" checked={meetingDetection}
      onChange={event=>update({meetingDetection:event.target.checked})}/>{translate("会議の開始を通知")}</label>
    <div className="notice-sources">
      <label data-setting="meetings.microphoneNotifications"><input type="checkbox" disabled={!meetingDetection} checked={notifyCall}
        onChange={event=>update({notifyCall:event.target.checked})}/>{translate("通話アプリやブラウザがマイクを使い始めたら通知")}</label>
      <label data-setting="meetings.calendarNotifications"><input type="checkbox" disabled={!meetingDetection || !calendar} checked={reminders}
        onChange={event=>update({reminders:event.target.checked})}/>{translate("カレンダーの予定の開始 1 分前に通知")}</label>
      {!meetingDetection ? <small role="status">{translate("通知を一時停止中です。録音の予約と自動停止には影響しません。")}</small>
        : !calendar ? <small>{translate("予定の通知には「カレンダー」で予定の表示をオンにしてください。")}</small>
        : !notifyCall && !reminders && <small role="status">{translate("通知を受け取るには、通知元を選んでください。")}</small>}
    </div>
    <NotificationStyle settings={settings} update={update}/>
  </div>;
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
