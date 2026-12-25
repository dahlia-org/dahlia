import { Archive, ArchiveRestore, Check, ChevronDown, FileArchive, FolderOpen, History, RefreshCw, ShieldCheck } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import { backupProjectConflict, type BackupFile, type BackupLocation, type BackupPreview, type BackupRequests } from "../../contract/backups";
import type { RequestClient } from "../../contract/request";
import type { StorageRequests } from "../../contract/volume";
import { ConfirmButton } from "../ConfirmButton";
import { language, translate } from "../language";
import { useBackupActions } from "./useBackupActions";
import { BackupDestination, destinations, SendBackup, type Destination } from "./BackupDestination";
import { useStorageAccounts } from "./useStorageAccounts";
import "./backups.css";

type Props = {
  api: RequestClient<BackupRequests & Pick<StorageRequests,"storageAccounts">>;
  location: BackupLocation;
  drive?: string;
  manage:()=>void;
  connecting: boolean;
  disabled: boolean;
  select: (location: BackupLocation) => void;
};
type Actions = ReturnType<typeof useBackupActions>;

function backupDate(name:string) {
  if (!/^\d{13}-[a-f0-9-]{36}(?:\.tar\.gz)?$/.test(name)) return name;
  return new Date(Number(name.slice(0,13))).toLocaleString(language(),{dateStyle:"medium",timeStyle:"medium"});
}

function BackupReview({preview,actions}:{preview:BackupPreview;actions:Actions}) {
  const dialog=useRef<HTMLDialogElement>(null);
  useEffect(()=>{dialog.current?.showModal();},[]);
  const keep=preview.canKeep;
  return <dialog className="settings backup-review" ref={dialog} aria-labelledby="review-backup" onCancel={actions.cancel}>
    <div className="backup-verified"><ShieldCheck/>{translate("検証済みのバックアップ")}</div>
    <h2 id="review-backup">{backupDate(preview.id)}</h2>
    <dl>
      <div><dt>{translate("会議")}</dt><dd>{preview.count}</dd></div>
      <div><dt>{translate("プロジェクト")}</dt><dd>{preview.projects}</dd></div>
      <div><dt>{translate("要約")}</dt><dd>{preview.summaries}</dd></div>
      <div><dt>{translate("文字起こし")}</dt><dd>{preview.transcripts}</dd></div>
      <div><dt>{translate("画像")}</dt><dd>{preview.images}</dd></div>
    </dl>
    {preview.projectConflict ? <p role="alert">{translate(backupProjectConflict)}</p> :
      <p>{translate("会議とプロジェクトを複製して追加します。既存の会議と予定の紐付けは変更しません。")}</p>}
    {keep && !preview.projectConflict && <small>{translate("あとで復元する場合は、会議を追加せずにこの Mac に保管できます。")}</small>}
    <div className="actions">
      <button type="button" autoFocus onClick={actions.cancel}>{translate("キャンセル")}</button>
      {keep && <button type="button" onClick={()=>actions.keep(preview.ticket)}>{translate("保管のみ")}</button>}
      <button type="button" className="primary" disabled={preview.projectConflict} onClick={()=>actions.restore(preview.ticket)}>{translate("コピーとして復元")}</button>
    </div>
  </dialog>;
}

function BackupRow({file,selected,choices,actions}:{file:BackupFile;selected?:Destination;choices:Destination[];actions:Actions}) {
  const [expanded,toggle]=useState(false);
  const {id}=file;
  const title=backupDate(file.name);
  return <li>
    <div className="backup-row">
      <button type="button" className="backup-name" aria-expanded={expanded} onClick={()=>toggle(!expanded)}>
        <ChevronDown/><span>{title}</span>
      </button>
      <button type="button" onClick={()=>actions.inspect(selected ? {remote:{location:selected.location,id}} : {localId:id})}>
        <ArchiveRestore/>{translate("復元内容を確認")}
      </button>
    </div>
    {expanded && <div className="backup-options">
      <small>{file.name}</small>
      <div className="actions">
        {!selected && <>
          <ConfirmButton label={translate("書き出す…")} message={translate("{0} のバックアップを暗号化していない .tar.gz ファイルとして書き出します。安全な保存先を選択してください。", title)} accept={()=>actions.save(id)}/>
          <button type="button" onClick={()=>actions.show(id)}><FolderOpen/>{translate("Finder で表示")}</button>
        </>}
        {selected && selected.location!=="drive" ? <ConfirmButton label={translate("完全に削除")} accept={()=>actions.remove(id)}
          message={translate("{0} を {1} から完全に削除しますか？この操作は取り消せません。",title,`${selected.label} · ${selected.path}`)}/>
          : <ConfirmButton label={translate("ゴミ箱へ移動")} message={translate("{0} を{1}のゴミ箱へ移動しますか？",title,selected?.label ?? translate("この Mac"))} accept={()=>actions.remove(id)}/>}
      </div>
      {!selected && <SendBackup choices={choices} title={title} send={location=>actions.send(id,location)}/>}
    </div>}
  </li>;
}

export function BackupSettings(props:Props) {
  const {api,drive,connecting,location}=props;
  const directory=useStorageAccounts(api,connecting);
  const choices=destinations(directory.accounts,drive);
  return <BackupHistory key={location==="drive" ? `drive:${drive ?? ""}` : location} {...props} directory={directory} choices={choices}/>;
}

function BackupHistory({api,location,connecting,disabled,select,manage,directory,choices}:Props & {
  directory:ReturnType<typeof useStorageAccounts>; choices:Destination[];
}) {
  const selected=choices.find(choice=>choice.location===location);
  const unavailable=location!=="mac" && !selected;
  const actions=useBackupActions(api,location,!connecting && !unavailable);
  const {files,preview,busy,result,error}=actions;
  return <fieldset className="details backup-settings" disabled={disabled || connecting}>
    <legend>{translate("会議のバックアップ")}</legend>
    <BackupDestination choices={choices} location={location} busy={!!busy} select={select} manage={manage} loading={!directory.accounts && !directory.error}/>
    {directory.error && <div role="alert">{directory.error} <button type="button" disabled={!!busy} onClick={directory.reload}>{translate("再試行")}</button></div>}
    <p>{translate("会議、予定の招待先、メモ、画像、プロジェクト、要約・文字起こしの履歴を保存します。音声、チャット、Agent、設定、接続情報は含みません。")}</p>
    <fieldset className="backup-controls" disabled={!!busy}>
      <div className="actions">
        {location!=="mac" ? <ConfirmButton disabled={unavailable} label={translate("バックアップを作成")} message={translate("会議のバックアップを暗号化せずに {0} へ送信しますか？",selected ? `${selected.label} · ${selected.path}` : "")} accept={actions.create}/>
          : <button type="button" className="primary" onClick={actions.create}><Archive/>{translate("バックアップを作成")}</button>}
        <button type="button" onClick={()=>actions.inspect({})}><FileArchive/>{translate("ファイルから読み込む…")}</button>
      </div>
      <div className="backup-heading">
        <h3><History/>{translate("保存済みのバックアップ")}{files && <span>{files.length}</span>}</h3>
        <button type="button" className="quiet" disabled={unavailable} onClick={actions.reload}><RefreshCw/>{translate("一覧を更新")}</button>
      </div>
      {files && !files.length && !busy && !error && <div className="backup-empty"><Archive/>{translate("この保存先にはまだバックアップがありません。")}</div>}
      {!unavailable && !!files?.length && <ul>{files.map(file=><BackupRow key={file.id} file={file} selected={selected} choices={choices} actions={actions}/>)}</ul>}
    </fieldset>
    {busy && <div role="status"><progress/>{translate(busy.message)}{busy.cancelable && <button type="button" onClick={actions.cancel}>{translate("中止")}</button>}</div>}
    {result && <div role="status"><Check/>{result}</div>}
    {error && <div role="alert">{error}</div>}
    {preview && <BackupReview preview={preview} actions={actions}/>}
  </fieldset>;
}
