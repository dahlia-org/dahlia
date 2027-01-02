import { createSignal, onCleanup, Show } from "solid-js";
import type { CalendarDirectoryRequests, CalendarFilter } from "../../contract/calendar";
import { includesCalendar, type CalendarSource } from "../../contract/calendar-selection";
import type { GoogleAccess, GoogleRequests, GoogleStatus } from "../../contract/library";
import type { Preferences } from "../../contract/preferences";
import type { RequestClient } from "../../contract/request";
import { calendarName } from "../calendar/coverage";
import { Confirm } from "../ConfirmButton";
import { requestError } from "../language-core";
import { createLanguage, createTranslator } from "../language";
import { latestRequest } from "../workspace-changes";
import { filters } from "./calendar-filters";
import { CalendarSelection } from "./CalendarSelection";
import { MeetingNotifications } from "./MeetingNotifications";

type Props={
  api:RequestClient<GoogleRequests & Pick<CalendarDirectoryRequests,"macCalendars">>;
  settings:Preferences;update:(patch:Partial<Preferences>)=>void;
  disabled:boolean;dirty:boolean;lock:(value:boolean)=>void;
};

export function CalendarSettings(props:Props) {
  const {api,update}=props;
  const t=createTranslator(),language=createLanguage();
  const [status,show]=createSignal<GoogleStatus>();
  const [error,fail]=createSignal("");
  const [pending,signingIn]=createSignal(false);
  const read=latestRequest();
  const google=()=>includesCalendar(props.settings.calendarSource,"google");
  const name=(source:CalendarSource)=>{language();return calendarName(source);};
  let active=true,working=false,authorizing=false;
  const refresh=()=>read.run(()=>api.googleStatus({}),show,reason=>fail(requestError(reason)));
  void refresh();
  onCleanup(()=>{
    active=false;read.cancel();
    if (authorizing) void api.cancelGoogle({}).catch(()=>{});
  });
  async function change(access?:GoogleAccess) {
    if (working || props.disabled || props.dirty) return;
    working=true;read.cancel();fail("");props.lock(true);
    try {
      if (access) {
        authorizing=true;signingIn(true);
        const result=await api.connectGoogle({access});
        if (active) show(result);
      } else {
        // The main process saves the calendar and backup changes and publishes preferences.
        await api.disconnectGoogle({});
        if (active) show(undefined);
      }
    } catch (reason) {if (active) fail(requestError(reason));}
    finally {
      authorizing=false;
      if (active) {signingIn(false);await refresh();}
      working=false;
      if (active) props.lock(false);
    }
  }
  return <fieldset class="details">
    <legend>{t("カレンダーと Google アカウント")}</legend>
    <fieldset class="details" disabled={props.disabled}>
      <label data-setting="calendar.sources">{t("予定の取得元")}
        <select onChange={event=>update({calendarSource:event.currentTarget.value as CalendarSource,calendar:false})}>
          {(["mac","google","both"] as const).map(source=>
            <option value={source} selected={props.settings.calendarSource===source}>{name(source)}</option>)}
        </select>
      </label>
      <div data-setting="calendar.selection" class="calendar-selection">
        <Show when={includesCalendar(props.settings.calendarSource,"mac")}>
          <CalendarSelection provider="mac" load={()=>api.macCalendars({})} selected={props.settings.calendarSelection.mac}
            change={mac=>update({calendarSelection:{...props.settings.calendarSelection,mac}})}/>
        </Show>
        <Show when={google()}>
          <Show when={status()?.calendar && (status()?.email || "google")} keyed fallback={<small>{t("Google カレンダーを接続すると予定表を選べます。")}</small>}>
            {_account=><CalendarSelection provider="google" load={()=>api.googleCalendars({})} selected={props.settings.calendarSelection.google}
              change={google=>update({calendarSelection:{...props.settings.calendarSelection,google}})}/>}
          </Show>
        </Show>
      </div>
      <label><input type="checkbox" name="calendar" role="switch" checked={props.settings.calendar}
        disabled={!props.settings.calendar && google() && !status()?.calendar} onChange={event=>update({calendar:event.currentTarget.checked})}/>{t("今後 7 日の予定を表示")}</label>
      <small>{t("会議に紐付けた予定の招待者の名前とメールアドレスは、この Mac に保存します。会議情報から紐付けを解除できます。")}</small>
      <small>{t("予定をオフにするかカレンダーを変更すると、自動録音の予約を解除します。")}</small>
      <MeetingNotifications settings={props.settings} update={update}/>
      <fieldset class="calendar-filters" disabled={!props.settings.calendar}>
        <legend>{t("一覧と通知に含める予定")}</legend>
        {(Object.keys(filters) as (keyof CalendarFilter)[]).map(key=><label data-setting={filters[key][0]}>
          <input type="checkbox" name={key} checked={props.settings[key]} onChange={event=>update({[key]:event.currentTarget.checked})}/>
          {t(filters[key][1])}
        </label>)}
        <small>{t("終日は通知・自動録音の対象外です。開始時に非表示の予定は録音しません。")}</small>
      </fieldset>
      <Show when={status()?.configured===false}><small>{t("Google 連携には起動時に Google OAuth クライアントの設定が必要です。")}</small></Show>
      <Show when={status()?.configured}>
        <small>{t("接続・解除はすぐに反映されます。認証情報はキーチェーンに保存します。")}{status()?.email}</small>
        {status()?.drive && <small>{t("Google Drive に接続済み")}</small>}
        <div class="actions">
          <button type="button" disabled={props.dirty} onClick={()=>void change("calendar")}>{t("Google カレンダーに{0}（読み取り）",t(status()?.calendar ? "再接続" : "接続"))}</button>
          <button type="button" disabled={props.dirty} onClick={()=>void change("drive")}>{t("Google Drive に{0}（バックアップ用）",t(status()?.drive ? "再接続" : "接続"))}</button>
          <Show when={status()?.email}><Confirm disabled={props.dirty} label={t("Google の接続を解除")} message={import.meta.env.MODE==="watch"
            ? t("この開発環境でのみカレンダーと Drive の接続と Google の自動録音予約を解除します。Google 側の権限、会議、バックアップは残ります。")
            : t("カレンダーと Drive の接続と Google の自動録音予約を解除します。同じ Google アカウントと OAuth プロジェクトを使う他の接続も無効になります。会議とバックアップは残ります。")}
            run={()=>void change()}/></Show>
        </div>
      </Show>
    </fieldset>
    <Show when={pending()}><div role="status">{t("ブラウザで認証してください。")}
      <button type="button" onClick={()=>void api.cancelGoogle({}).catch(reason=>fail(requestError(reason)))}>{t("Google 接続を中止")}</button>
    </div></Show>
    <Show when={error()}><p role="alert">{error()} <button type="button" disabled={props.disabled} onClick={()=>{fail("");void refresh();}}>{t("再試行")}</button></p></Show>
  </fieldset>;
}
