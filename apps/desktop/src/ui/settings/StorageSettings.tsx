import { ArrowRight, Check, Cloud, Database, HardDrive, KeyRound, Pencil } from "@lucide/solid";
import { createEffect, createSignal, For, onCleanup, Show } from "solid-js";
import type { RequestClient } from "../../contract/request";
import type { GoogleRequests } from "../../contract/library";
import { volumeDirectory, volumeNamespace, type StorageAccount, type StorageRequests, type VolumeChange } from "../../contract/volume";
import { Confirm } from "../ConfirmButton";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { latestRequest } from "../workspace-changes";
import "./storage.css";

type DirectoryAPI=RequestClient<Pick<StorageRequests,"storageAccounts"> & Pick<GoogleRequests,"googleStatus">>;

export function createStorageDirectory(api:DirectoryAPI) {
  const [accounts,setAccounts]=createSignal<StorageAccount[]>();
  const [drive,setDrive]=createSignal<string>();
  const [googleError,googleFailed]=createSignal("");
  const [storageError,storageFailed]=createSignal("");
  const [checked,markChecked]=createSignal(false);
  const storage=latestRequest(),google=latestRequest();
  function reload() {
    storageFailed("");setAccounts(undefined);
    return storage.run(()=>api.storageAccounts({}),setAccounts,reason=>storageFailed(requestError(reason)));
  }
  function checkDrive() {
    googleFailed("");setDrive(undefined);markChecked(false);
    return google.run(()=>api.googleStatus({}),status=>{
      if (status.drive) setDrive(status.email || "Google Drive");
      markChecked(true);
    },reason=>{googleFailed(requestError(reason));markChecked(true);});
  }
  createEffect(()=>true,()=>{void reload();void checkDrive();});
  onCleanup(()=>{storage.cancel();google.cancel();});
  return {accounts,drive,checked,reload,checkDrive,googleError,storageError};
}

type Props={
  api:RequestClient<StorageRequests> & DirectoryAPI;
  disabled:boolean;
  lock:(value:boolean)=>void;
  open:(page:"calendar"|"backup"|"providers")=>void;
  changed:()=>Promise<void>;
};

function VolumeRow(props:{account:StorageAccount;editing:boolean;edit:(host:string)=>void;change:(input:VolumeChange)=>void}) {
  const t=createTranslator();
  const {host,volume}=props.account;
  const [value,setValue]=createSignal(volume?.namespace ?? "");
  const previous=volume?.key ?? null;
  const valid=()=>!!volumeNamespace(value());
  const save=()=>{
    if (valid() && value().trim()!==volume?.namespace) props.change({host,previous,namespace:value().trim()});
  };
  return <li>
    <div class="storage-row">
      <Database aria-hidden="true"/>
      <div><strong>{host}</strong>
        {volume ? <><small>{volume.owner}</small><code dir="ltr">{volumeDirectory(volume)}</code></>
          : <small>{t("カタログとスキーマは未設定です。")}</small>}
      </div>
      {!props.editing && <button type="button" onClick={()=>{setValue(volume?.namespace ?? "");props.edit(host);}}>
        {volume ? <><Pencil/>{t("変更する")}</> : t("保存場所を設定")}
      </button>}
    </div>
    {props.editing && <div class="volume-editor">
      <label>{t("カタログとスキーマ")}<input ref={field=>queueMicrotask(()=>field.focus())} autocomplete="off" autocapitalize="off" spellcheck={false}
        value={value()} placeholder="catalog.schema" aria-invalid={value() && !valid() ? "true" : "false"}
        onInput={event=>setValue(event.currentTarget.value)} onKeyDown={event=>{
          if (event.isComposing || event.keyCode===229) return;
          if (event.key==="Enter") { event.preventDefault(); save(); }
          if (event.key==="Escape") { event.preventDefault(); event.stopPropagation(); props.edit(""); }
        }}/></label>
      {!!value() && !valid() && <small role="alert">{t("catalog.schema の形式で入力してください。")}</small>}
      <small>{volume ? t("変更しても既存のバックアップは移動しません。保存先は選び直してください。")
        : t("同じアカウントでファイルと Unity Catalog へのアクセスを許可します。ここでは会議を送信しません。")}</small>
      <div class="actions">
        {volume && <Confirm disabled={false} label={t("保存場所を解除")} message={t("{0} のストレージ接続を解除しますか？保存済みのファイルと AI 接続は残ります。",host)}
          run={()=>props.change({host,previous,namespace:null})}/>}
        <button type="button" onClick={()=>props.edit("")}>{t("キャンセル")}</button>
        <button type="button" class="primary" disabled={!valid() || value().trim()===volume?.namespace} onClick={save}>
          {volume ? t("保存場所を変更") : <><KeyRound/>{t("接続して保存")}</>}
        </button>
      </div>
    </div>}
  </li>;
}

export function StorageSettings(props:Props) {
  const {api,open}=props;
  const t=createTranslator();
  const directory=createStorageDirectory(api);
  const [editor,edit]=createSignal("");
  const [pending,setPending]=createSignal<VolumeChange>();
  const [result,setResult]=createSignal("");
  const [error,setError]=createSignal("");
  let active=true,current:VolumeChange|undefined,canceled=false;

  function cancel() {
    canceled=true;
    void api.cancelVolumeSignIn({}).catch(reason=>{if (active) setError(requestError(reason));});
  }
  onCleanup(()=>{active=false;if (current && !current.previous) cancel();});

  async function change(input:VolumeChange) {
    if (current || props.disabled) return;
    canceled=false;current=input;
    setPending(input);props.lock(true);setError("");setResult("");
    try {
      await api.changeVolume(input);
      if (!active) return;
      edit("");
      setResult(input.namespace ? t("保存場所を設定しました。") : t("保存場所を解除しました。"));
      await Promise.all([directory.reload(),props.changed()]);
    } catch (reason) {
      if (!active) return;
      if (!canceled) setError(requestError(reason));
      else await directory.reload();
    } finally {
      current=undefined;
      if (active) {setPending(undefined);props.lock(false);}
    }
  }
  return <div class="storage-settings">
    <fieldset class="details" disabled={props.disabled || !!pending()}>
      <legend>{t("保存場所")}</legend>
      <p>{t("接続先ごとのバックアップ用フォルダです。会議の原本はこの Mac に残ります。")}</p>
      <ul>
        <li><div class="storage-row"><HardDrive aria-hidden="true"/><div><strong>{t("この Mac のみ")}</strong>
          <code dir="ltr">~/{import.meta.env.DAHLIA_DATA_FOLDER ?? "Library/Application Support/Dahlia Bun"}/Backups</code></div>
          <button type="button" onClick={()=>open("backup")}>{t("バックアップを開く")}<ArrowRight/></button></div></li>
        <li><div class="storage-row"><Cloud aria-hidden="true"/><div><strong>Google Drive</strong>
          {directory.drive() ? <><small>{directory.drive()}</small><code>Dahlia Bun / backup</code></> : <small>{t(directory.checked() ? "接続していません" : "確認中…")}</small>}</div>
          <button type="button" onClick={()=>open("calendar")}>{t("Google の設定")}<ArrowRight/></button></div></li>
      </ul>
      <Show when={directory.googleError()}><div role="alert">{directory.googleError()} <button type="button" onClick={directory.checkDrive}>{t("再試行")}</button></div></Show>
      <div class="storage-heading"><h3>Databricks</h3>
        <button type="button" onClick={()=>open("providers")}>{t("AI アカウント")}<ArrowRight/></button></div>
      {directory.accounts()?.length ? <ul><For each={directory.accounts()}>{account=><VolumeRow
        account={account} editing={editor()===account.host} edit={host=>{edit(host);setError("");setResult("");}} change={change}/>}</For></ul>
        : directory.storageError() ? <div role="alert">{directory.storageError()} <button type="button" onClick={directory.reload}>{t("再試行")}</button></div>
        : directory.accounts() ? <small>{t("「AI アカウント」でワークスペースに接続すると、ここで保存場所を設定できます。")}</small>
        : <small role="status">{t("確認中…")}</small>}
      {!!directory.accounts()?.length && <small>{t("初回の送信時に、本人所有のマネージドボリュームがなければ作成します。設定はこの Mac にすぐ保存されます。")}</small>}
    </fieldset>
    {pending() && <div role="status"><progress/>{pending()?.previous ? t("保存中…") : t("ブラウザで認証してください。")}
      {!pending()?.previous && <button type="button" onClick={cancel}>{t("中止")}</button>}</div>}
    {result() && <div role="status"><Check/>{result()}</div>}
    {error() && <div role="alert">{error()}</div>}
  </div>;
}
