import { FileText, Folder, FolderOpen, FolderPlus, LockKeyhole, Plus, X } from "lucide-react";
import { useEffect, useId, useState } from "react";
import { fileLocationLimit, locationAlias, type ChatFileRequests, type FileLocation, type FilePermission } from "../../contract/chat-files";
import type { RequestClient } from "../../contract/request";
import { requestError, translate } from "../language";
import "./chat-files.css";

type Props = {api: RequestClient<ChatFileRequests>; disabled: boolean};
type Change = (location: FileLocation, permission: FilePermission | "remove") => void;

type Feedback = {target: string; error?: string};

function LocationFeedback({feedback, id}: {feedback?: Feedback; id?: string}) {
  if (!feedback) return null;
  return <small id={id} className="location-feedback" role={feedback.error ? "alert" : "status"}>
    {feedback.error ?? translate("アクセス権を確認中…")}
  </small>;
}

function LocationRow({location, change, feedback}: {location: FileLocation; change: Change; feedback?: Feedback}) {
  const Icon = location.directory ? Folder : FileText;
  const statusId = useId();
  const name = location.path.split("/").at(-1)!;
  const remove = translate("{0} の許可を解除", name);
  return <li className="chat-location">
    <div className="location-name">
      <Icon aria-hidden="true"/>
      <div><strong>{name}</strong><code>{locationAlias(location)}</code>
        <small dir="ltr">{location.path}</small></div>
    </div>
    <div className="location-controls">
      <select aria-label={translate("{0} のアクセス権", name)} value={location.permission} aria-describedby={feedback ? statusId : undefined}
        onChange={event => change(location, event.target.value === "write" ? "write" : "read")}>
        <option value="read">{translate("読み取りのみ")}</option>
        <option value="write">{translate("読み書き")}</option>
      </select>
      <button type="button" className="quiet" aria-label={remove} onClick={() => change(location, "remove")}><X/></button>
    </div>
    <LocationFeedback feedback={feedback} id={statusId}/>
  </li>;
}

export function ChatFileSettings({api, disabled}: Props) {
  const [locations, setLocations] = useState<FileLocation[]>();
  const [feedback, setFeedback] = useState<Feedback>();
  const pending = !!feedback && !feedback.error;
  const notice = (target: string) => feedback?.target === target ? feedback : undefined;
  useEffect(() => {
    let mounted = true;
    api.chatFileLocations({}).then(items => { if (mounted) setLocations(items); }, reason => {
      if (mounted) setFeedback({target: "load", error: requestError(reason)});
    });
    return () => { mounted = false; };
  }, [api]);

  async function update(target: string, operation: () => Promise<FileLocation[]>) {
    setFeedback({target});
    try {
      setLocations(await operation());
      setFeedback(undefined);
    } catch (reason) { setFeedback({target, error: requestError(reason)}); }
  }

  const change: Change = ({id}, permission) => void update(id, () => api.changeChatLocation({id, permission}));
  const choose = (working: boolean) => void update(working ? "work" : "add", () => api.chooseChatLocation({working}));
  const row = (location: FileLocation) => <LocationRow key={location.id} location={location} change={change} feedback={notice(location.id)}/>;
  const work = locations?.find(item => item.working);
  const others = locations?.filter(item => !item.working) ?? [];
  const full = locations?.length === fileLocationLimit;
  return <fieldset className="chat-files" disabled={disabled || pending || !locations} aria-busy={pending || !locations && !feedback}>
    <legend>{translate("チャットのファイル")}</legend>
    <p>{translate("個人・会議チャットで使う場所を選びます。AI への送信とファイルの保存は、フルアクセスでも毎回確認します。")}</p>
    <div className="location-section" data-setting="agents.workingDirectory" tabIndex={-1}>
      <h3>{translate("作業フォルダ")}</h3>
      {locations && <>
        {work ? <><ul>{row(work)}</ul>
          <button type="button" className="quiet" onClick={() => choose(true)}><FolderOpen/>{translate("作業フォルダを変更")}</button></> :
          <button type="button" className="location-choose" disabled={full} onClick={() => choose(true)}>
            <FolderPlus/>{translate("作業フォルダを選択")}
          </button>}
        <LocationFeedback feedback={notice("work")}/>
      </>}
    </div>
    <div className="location-section" data-setting="agents.fileAccess" tabIndex={-1}>
      <h3>{translate("追加の許可")}</h3>
      {locations && <>
        {!!others.length && <ul>{others.map(row)}</ul>}
        <button type="button" className="quiet" disabled={full} onClick={() => choose(false)}><Plus/>{translate("ファイルまたはフォルダを追加")}</button>
        <LocationFeedback feedback={notice("add")}/>
        {full && <small>{translate("許可する場所は16件までです。")}</small>}
      </>}
    </div>
    {locations && <div className="location-help"><LockKeyhole aria-hidden="true"/><div>
      <strong>{translate(locations.length ? "この Mac にすぐ保存されます" : "ファイルへのアクセスはオフです")}</strong>
      <small>{locations.length ? translate("チャットでは名前の横の短い ID で場所を指定できます。許可を変更すると、確認待ちのファイル操作は取り消されます。") :
        translate("場所を追加すると、読み取りのみで開始します。保存も許可するには「読み書き」に変更します。")}</small>
      <small>{translate("ホーム内の UTF-8 文書（TXT、Markdown、CSV、TSV）で、1件 64 KB まで。非表示項目、リンク、保護された場所は対象外です。")}</small>
    </div></div>}
    <LocationFeedback feedback={notice("load")}/>
  </fieldset>;
}
