import { translate } from "../language";
import { useEffect, useRef, useState } from "react";
import type { RequestClient } from "../../contract/request";
import type { CalendarDirectoryRequests, CalendarFilter, CalendarPreferences } from "../../contract/calendar";
import { includesCalendar, withoutGoogle } from "../../contract/calendar-selection";
import { calendarName } from "../calendar/coverage";
import { CalendarSelection } from "./CalendarSelection";
import type { GoogleAccess, GoogleStatus, GoogleRequests } from "../../contract/library";
import { ConfirmButton } from "../ConfirmButton";
import { MeetingNotifications } from "./MeetingNotifications";
import type { MeetingNotificationSettings } from "../../contract/meeting-notification";

type Props = {
  api: RequestClient<GoogleRequests & CalendarDirectoryRequests>;
  settings: CalendarPreferences & MeetingNotificationSettings;
  update: (patch: Partial<CalendarPreferences & MeetingNotificationSettings>) => void;
  disabled: boolean;
  lock: (locked: boolean) => void;
  onDrive: (account: string | undefined) => void;
  onDisconnect: () => void;
};

const filters = {
  includeSolo:["calendar.withoutOtherAttendees","ほかの参加者がいない予定"],
  includeOffline:["calendar.withoutMeetingURL","通話リンクのない予定"],
  includeUnconfirmed:["calendar.unconfirmed","未回答・仮承諾"],
  includeDeclined:["calendar.declined","辞退した予定"],
  includeAway:["calendar.outOfOffice","不在の予定"],
  includeAllDay:["calendar.allDay","終日の予定"],
} as const satisfies Record<keyof CalendarFilter, [string,string]>;

function EventFilters({settings, update}: Pick<Props, "settings" | "update">) {
  return <fieldset className="calendar-filters" disabled={!settings.calendar}>
    <legend>{translate("一覧と通知に含める予定")}</legend>
    {(Object.keys(filters) as (keyof CalendarFilter)[]).map(key => <label key={key} data-setting={filters[key][0]}>
      <input type="checkbox" name={key} checked={settings[key]} onChange={event => update({[key]:event.target.checked})}/>
      {translate(filters[key][1])}
    </label>)}
    <small>{translate("終日は通知・自動録音の対象外です。開始時に非表示の予定は録音しません。")}</small>
  </fieldset>;
}

export function GoogleSettings({api,settings,update,disabled,lock,onDrive,onDisconnect}:Props) {
  const [status,setStatus]=useState<GoogleStatus>();
  const [error,setError]=useState("");
  const [pending,setPending]=useState(false);
  const signingIn=useRef(false);
  const google=includesCalendar(settings.calendarSource,"google");
  useEffect(()=>{
    void api.googleStatus({}).then(setStatus).catch(reason=>setError(String(reason)));
    return ()=>{if (signingIn.current) void api.cancelGoogle({}).catch(()=>{});};
  },[api]);
  useEffect(()=>onDrive(status?.drive ? status.email || "Google Drive" : undefined),[status,onDrive]);
  async function change(access?:GoogleAccess) {
    setError(""); lock(true);
    try {
      if (access) {
        signingIn.current=true; setPending(true);
        setStatus(await api.connectGoogle({access}));
      } else await api.disconnectGoogle({});
    } catch (reason) { setError(String(reason)); }
    finally {
      signingIn.current=false; setPending(false);
      try {
        const current=await api.googleStatus({});
        setStatus(current);
        if (!access && !current.email) {
          update(withoutGoogle(settings));
          onDisconnect();
        }
      } catch (reason) { setError(String(reason)); }
      lock(false);
    }
  }
  return <fieldset className="details">
    <legend>{translate("カレンダーと Google アカウント")}</legend>
    <fieldset className="details" disabled={disabled}>
      <label data-setting="calendar.sources">{translate("予定の取得元")}<select value={settings.calendarSource} onChange={event=>update({calendarSource:event.target.value as CalendarPreferences["calendarSource"],calendar:false})}>
        {(["mac","google","both"] as const).map(source=><option key={source} value={source}>{calendarName(source)}</option>)}
      </select></label>
      <div data-setting="calendar.selection" className="calendar-selection">
        {includesCalendar(settings.calendarSource,"mac") && <CalendarSelection provider="mac" load={()=>api.macCalendars({})}
          selected={settings.calendarSelection.mac} change={mac=>update({calendarSelection:{...settings.calendarSelection,mac}})}/>}
        {google && (status?.calendar ? <CalendarSelection key={status.email} provider="google" load={()=>api.googleCalendars({})}
          selected={settings.calendarSelection.google} change={google=>update({calendarSelection:{...settings.calendarSelection,google}})}/>
          : <small>{translate("Google カレンダーを接続すると予定表を選べます。")}</small>)}
      </div>
      <label><input type="checkbox" role="switch" checked={settings.calendar} disabled={google && !status?.calendar} onChange={event=>update({calendar:event.target.checked})}/>{translate("今後 7 日の予定を表示")}</label>
      <small>{translate("会議に紐付けた予定の招待者の名前とメールアドレスは、この Mac に保存します。会議情報から紐付けを解除できます。")}</small>
      <small>{translate("予定をオフにするかカレンダーを変更すると、自動録音の予約を解除します。")}</small>
      <MeetingNotifications settings={settings} update={update}/>
      <EventFilters settings={settings} update={update}/>
      {status?.configured===false && <small>{translate("Google 連携には起動時に Google OAuth クライアントの設定が必要です。")}</small>}
      {status?.configured && <>
        <small>{translate("接続・解除はすぐに反映されます。認証情報はキーチェーンに保存します。")}{status.email}</small>
        {status.drive && <small>{translate("Google Drive に接続済み")}</small>}
        <div className="actions">
          <button type="button" onClick={()=>change("calendar")}>{translate("Google カレンダーに{0}（読み取り）", translate(status.calendar ? "再接続" : "接続"))}</button>
          <button type="button" onClick={()=>change("drive")}>{translate("Google Drive に{0}（バックアップ用）", translate(status.drive ? "再接続" : "接続"))}</button>
          {status.email && <ConfirmButton label={translate("Google の接続を解除")} message={import.meta.env.MODE === "watch"
            ? translate("この開発環境でのみカレンダーと Drive の接続と Google の自動録音予約を解除します。Google 側の権限、会議、バックアップは残ります。")
            : translate("カレンダーと Drive の接続と Google の自動録音予約を解除します。同じ Google アカウントと OAuth プロジェクトを使う他の接続も無効になります。会議とバックアップは残ります。")} accept={()=>change()}/>}
        </div>
      </>}
    </fieldset>
    {pending && <div role="status">{translate("ブラウザで認証してください。")}<button type="button" onClick={()=>void api.cancelGoogle({}).catch(reason=>setError(String(reason)))}>{translate("Google 接続を中止")}</button></div>}
    {error && <p role="alert">{error}</p>}
  </fieldset>;
}
