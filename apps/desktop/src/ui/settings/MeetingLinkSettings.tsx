import { createEffect, createMemo, createSignal, For, onCleanup, Show } from "solid-js";
import { RefreshCw, RotateCcw } from "@lucide/solid";
import type { PreferenceRequests } from "../../contract/preferences";
import type { RequestClient } from "../../contract/request";
import { defaultMeetingLinks, meetingLinkFields, meetingLinkOptions, type MeetingApplication,
  type MeetingLinkField, type MeetingLinkPreferences } from "../../contract/meeting-links";
import { createTranslator } from "../language";
import { latestRequest } from "../workspace-changes";
import "./meeting-links.css";

type Props={
  api:Pick<RequestClient<PreferenceRequests>,"meetingApplications">;
  settings:MeetingLinkPreferences;update:(patch:Partial<MeetingLinkPreferences>)=>void;disabled:boolean;
};

export function MeetingLinkSettings(props:Props) {
  const t=createTranslator();
  const [installed,receive]=createSignal<MeetingApplication[]>();
  const [failed,fail]=createSignal(false);
  const request=latestRequest();
  onCleanup(request.cancel);
  function reload() {
    fail(false);receive(undefined);
    void request.run(()=>props.api.meetingApplications({}),receive,()=>fail(true));
  }
  createEffect(()=>true,reload);
  const loading=()=>!installed() && !failed();
  const names=createMemo(()=>new Map(installed()?.map(app=>[`application:${app.id}`,app.name])));
  const system=()=>t("macOS の既定");
  const common=()=>names().get(props.settings.meetingLinkDefault) ?? system();
  const modified=()=>meetingLinkFields.some(({key})=>props.settings[key]!==defaultMeetingLinks[key]);
  function row(field:MeetingLinkField) {
    const {key,name,domain,service}=field;
    const value=()=>props.settings[key];
    const options=createMemo(()=>meetingLinkOptions(field,installed() ?? []));
    const missing=()=>!options().includes(value());
    const label=()=>name || t("共通のブラウザ");
    return <label data-setting={`meetingLinks.${service}`}>
      <span>{label()}{domain && <small>{domain}</small>}</span>
      <select aria-label={label()} name={key} onChange={event=>props.update({[key]:event.currentTarget.value})}>
        <Show when={missing()}><option value={value()} selected disabled>{value().slice("application:".length)}</option></Show>
        <For each={options()}>{option=><option value={option} selected={option===value()}>
          {option==="inherit" ? t("共通 · {0}",common()) : option==="system" ? system() : names().get(option)}
        </option>}</For>
      </select>
      <Show when={missing() && installed()}><small class="link-missing">{t("このアプリは見つかりません。代わりに {0} で開きます。",service==="default" ? system() : common())}</small></Show>
    </label>;
  }
  return <fieldset class="details meeting-links" disabled={props.disabled}>
    <legend>{t("会議リンク")}</legend>
    <p>{t("予定や会議から参加するときに使うアプリを選びます。")}</p>
    <div class="link-default">{row(meetingLinkFields[0])}</div>
    <div class="link-services"><h3>{t("サービスごとの設定")}</h3>{meetingLinkFields.slice(1).map(row)}</div>
    <small>{t("指定したアプリで開けない場合は共通のブラウザ、次に macOS の既定で開きます。")}</small>
    <Show when={failed()}><p role="alert">{t("会議リンクを開くアプリを取得できませんでした。")}</p></Show>
    <div class="link-actions">
      <button type="button" class="quiet" disabled={loading()} onClick={reload}>
        <RefreshCw/>{loading() ? t("読み込み中…") : t("アプリを再確認")}
      </button>
      <button type="button" class="quiet" disabled={!modified()} onClick={()=>props.update(defaultMeetingLinks)}>
        <RotateCcw/>{t("標準の値に戻す")}
      </button>
    </div>
  </fieldset>;
}
