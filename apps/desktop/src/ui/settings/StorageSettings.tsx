import { ArrowRight, Check, Cloud, Database, HardDrive, KeyRound, Pencil } from "lucide-react";
import { useEffect, useRef, useState } from "react";
import type { RequestClient } from "../../contract/request";
import { volumeDirectory, volumeNamespace, type StorageAccount, type StorageRequests, type VolumeChange, type VolumeKey } from "../../contract/volume";
import { ConfirmButton } from "../ConfirmButton";
import { requestError, translate } from "../language";
import { useStorageAccounts } from "./useStorageAccounts";
import "./storage.css";

type Props={
  api:RequestClient<StorageRequests>;
  disabled:boolean;
  drive?:string;
  lock:(value:boolean)=>void;
  open:(page:"calendar"|"backup"|"providers")=>void;
  changed:(previous:VolumeKey|null)=>void;
};

type RowProps={
  account:StorageAccount;
  editing:boolean;
  edit:(host:string)=>void;
  change:(change:VolumeChange)=>void;
};

function VolumeRow({account:{host,volume},editing,edit,change}:RowProps) {
  const [value,setValue]=useState("");
  const previous=volume?.key ?? null;
  const valid=!!volumeNamespace(value);
  const save=()=>{
    if (valid && value.trim()!==volume?.namespace) change({host,previous,namespace:value.trim()});
  };
  return <li>
    <div className="storage-row">
      <Database aria-hidden/>
      <div><strong>{host}</strong>
        {volume ? <><small>{volume.owner}</small><code dir="ltr">{volumeDirectory(volume)}</code></>
          : <small>{translate("カタログとスキーマは未設定です。")}</small>}
      </div>
      {!editing && <button type="button" onClick={()=>{setValue(volume?.namespace ?? "");edit(host);}}>
        {volume ? <><Pencil/>{translate("変更する")}</> : translate("保存場所を設定")}
      </button>}
    </div>
    {editing && <div className="volume-editor">
      <label>{translate("カタログとスキーマ")}<input autoFocus autoComplete="off" autoCapitalize="off" spellCheck={false}
        value={value} placeholder="catalog.schema" aria-invalid={!!value && !valid}
        onChange={event=>setValue(event.target.value)} onKeyDown={event=>{
          if (event.nativeEvent.isComposing) return;
          if (event.key==="Enter") { event.preventDefault(); save(); }
          if (event.key==="Escape") { event.preventDefault(); event.stopPropagation(); edit(""); }
        }}/></label>
      {!!value && !valid && <small role="alert">{translate("catalog.schema の形式で入力してください。")}</small>}
      <small>{volume ? translate("変更しても既存のバックアップは移動しません。保存先は選び直してください。")
        : translate("同じアカウントでファイルと Unity Catalog へのアクセスを許可します。ここでは会議を送信しません。")}</small>
      <div className="actions">
        {volume && <ConfirmButton label={translate("保存場所を解除")} message={translate("{0} のストレージ接続を解除しますか？保存済みのファイルと AI 接続は残ります。",host)}
          accept={()=>change({host,previous,namespace:null})}/>}
        <button type="button" onClick={()=>edit("")}>{translate("キャンセル")}</button>
        <button type="button" className="primary" disabled={!valid || value.trim()===volume?.namespace} onClick={save}>
          {volume ? translate("保存場所を変更") : <><KeyRound/>{translate("接続して保存")}</>}
        </button>
      </div>
    </div>}
  </li>;
}

export function StorageSettings({api,drive,disabled,lock,open,changed}:Props) {
  const directory=useStorageAccounts(api);
  const [editor,edit]=useState("");
  const [pending,setPending]=useState<VolumeChange>();
  const [result,setResult]=useState("");
  const [error,setError]=useState("");
  const current=useRef<VolumeChange|undefined>(undefined);
  const canceled=useRef(false);

  function cancel() {
    canceled.current=true;
    void api.cancelVolumeSignIn({}).catch(reason=>setError(requestError(reason)));
  }

  useEffect(()=>()=>{if (current.current && !current.current.previous) cancel();},[api]);

  async function change(input:VolumeChange) {
    if (current.current) return;
    canceled.current=false;
    current.current=input;
    setPending(input); lock(true); setError(""); setResult("");
    try {
      await api.changeVolume(input);
      changed(input.previous);
      edit("");
      setResult(input.namespace ? translate("保存場所を設定しました。") : translate("保存場所を解除しました。"));
      await directory.reload();
    } catch (reason) {
      if (!canceled.current) setError(requestError(reason));
      else await directory.reload();
    } finally { current.current=undefined; setPending(undefined); lock(false); }
  }

  return <div className="storage-settings">
    <fieldset className="details" disabled={disabled || !!pending}>
      <legend>{translate("保存場所")}</legend>
      <p>{translate("接続先ごとのバックアップ用フォルダです。会議の原本はこの Mac に残ります。")}</p>
      <ul>
        <li><div className="storage-row"><HardDrive aria-hidden/><div><strong>{translate("この Mac のみ")}</strong>
          <code dir="ltr">~/{import.meta.env.DAHLIA_DATA_FOLDER ?? "Library/Application Support/Dahlia Bun"}/Backups</code></div>
          <button type="button" onClick={()=>open("backup")}>{translate("バックアップを開く")}<ArrowRight/></button></div></li>
        <li><div className="storage-row"><Cloud aria-hidden/><div><strong>Google Drive</strong>
          {drive ? <><small>{drive}</small><code>Dahlia Bun / backup</code></> : <small>{translate("接続していません")}</small>}</div>
          <button type="button" onClick={()=>open("calendar")}>{translate("Google の設定")}<ArrowRight/></button></div></li>
      </ul>
      <div className="storage-heading"><h3>Databricks</h3>
        <button type="button" onClick={()=>open("providers")}>{translate("プロバイダー")}<ArrowRight/></button></div>
      {directory.accounts?.length ? <ul>{directory.accounts.map(account=><VolumeRow key={account.host}
        account={account} editing={editor===account.host} edit={host=>{edit(host);setError("");setResult("");}} change={change}/>)}</ul>
        : directory.error ? <div role="alert">{directory.error} <button type="button" onClick={directory.reload}>{translate("再試行")}</button></div>
        : directory.accounts ? <small>{translate("「AI アカウント」の詳細設定でワークスペースに接続すると、ここで保存場所を設定できます。")}</small>
        : <small role="status">{translate("確認中…")}</small>}
      {!!directory.accounts?.length && <small>{translate("初回の送信時に、本人所有のマネージドボリュームがなければ作成します。設定はこの Mac にすぐ保存されます。")}</small>}
    </fieldset>
    {pending && <div role="status"><progress/>{pending.previous ? translate("保存中…") : translate("ブラウザで認証してください。")}
      {!pending.previous && <button type="button" onClick={cancel}>{translate("中止")}</button>}</div>}
    {result && <div role="status"><Check/>{result}</div>}
    {error && <div role="alert">{error}</div>}
  </div>;
}
