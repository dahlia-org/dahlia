import { useEffect, useState } from "react";
import { RefreshCw, RotateCcw } from "lucide-react";
import type { PreferenceRequests } from "../../contract/preferences";
import type { RequestClient } from "../../contract/request";
import { defaultMeetingLinks, meetingLinkFields, meetingLinkOptions, type MeetingApplication,
  type MeetingLinkField, type MeetingLinkPreferences } from "../../contract/meeting-links";
import { translate } from "../language";
import "./meeting-links.css";

type Props = {
  api: Pick<RequestClient<PreferenceRequests>,"meetingApplications">;
  settings: MeetingLinkPreferences;
  update: (change:Partial<MeetingLinkPreferences>)=>void;
  disabled: boolean;
};

export function MeetingLinkSettings({api,settings,update,disabled}:Props) {
  const [installed,receive] = useState<MeetingApplication[]>();
  const [attempt,reload] = useState(0);
  const [failed,setFailed] = useState(false);
  useEffect(()=>{
    let active = true;
    void api.meetingApplications({}).then(items=>{
      if (active) receive(items);
    },()=>{if (active) setFailed(true);});
    return ()=>{active=false;};
  },[api,attempt]);

  const loading = !installed && !failed;
  const names = new Map(installed?.map(app=>[`application:${app.id}`,app.name]));
  const system = translate("macOS の既定");
  const common = names.get(settings.meetingLinkDefault) ?? system;
  const modified = meetingLinkFields.some(({key})=>settings[key]!==defaultMeetingLinks[key]);

  function row(field:MeetingLinkField) {
    const {key,name,domain,service} = field;
    const value = settings[key];
    const options = meetingLinkOptions(field,installed ?? []);
    const missing = !options.includes(value);
    const label = name || translate("共通のブラウザ");
    return <label key={key} data-setting={`meetingLinks.${service}`}>
      <span>{label}{domain && <small>{domain}</small>}</span>
      <select aria-label={label} name={key} value={value} onChange={event=>update({[key]:event.target.value})}>
        {missing && <option value={value} disabled>{value.slice("application:".length)}</option>}
        {options.map(option=><option key={option} value={option}>
          {option==="inherit" ? translate("共通 · {0}",common) : option==="system" ? system : names.get(option)}
        </option>)}
      </select>
      {missing && installed && <small className="link-missing">{translate("このアプリは見つかりません。代わりに {0} で開きます。",service==="default" ? system : common)}</small>}
    </label>;
  }

  return <fieldset className="details meeting-links" disabled={disabled}>
    <legend>{translate("会議リンク")}</legend>
    <p>{translate("予定や会議から参加するときに使うアプリを選びます。")}</p>
    <div className="link-default">{row(meetingLinkFields[0])}</div>
    <div className="link-services">
      <h3>{translate("サービスごとの設定")}</h3>
      {meetingLinkFields.slice(1).map(row)}
    </div>
    <small>{translate("指定したアプリで開けない場合は共通のブラウザ、次に macOS の既定で開きます。")}</small>
    {failed && <p role="alert">{translate("会議リンクを開くアプリを取得できませんでした。")}</p>}
    <div className="link-actions">
      <button type="button" className="quiet" disabled={loading} onClick={()=>{receive(undefined);setFailed(false);reload(value=>value+1);}}>
        <RefreshCw/>{loading ? translate("読み込み中…") : translate("アプリを再確認")}
      </button>
      <button type="button" className="quiet" disabled={!modified} onClick={()=>update(defaultMeetingLinks)}>
        <RotateCcw/>{translate("標準の値に戻す")}
      </button>
    </div>
  </fieldset>;
}
