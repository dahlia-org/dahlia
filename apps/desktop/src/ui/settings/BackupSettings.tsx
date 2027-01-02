import { Archive, ArchiveRestore, Check, ChevronDown, Cloud, Database, FileArchive, FolderOpen, HardDrive, History, RefreshCw, Settings2, ShieldCheck } from "@lucide/solid";
import { createEffect, createMemo, createSignal, For, onCleanup, Show, untrack } from "solid-js";
import { backupProjectConflict, type BackupFile, type BackupLocation, type BackupPreview, type BackupRequests, type RemoteLocation } from "../../contract/backups";
import type { RequestClient } from "../../contract/request";
import { Confirm } from "../ConfirmButton";
import { createTranslator } from "../language";
import { backupActions, type BackupState } from "./backup-actions";
import { backupDate, destinations, type Destination } from "./backup-destinations";
import { createStorageDirectory } from "./StorageSettings";
import "./backups.css";

type Props={
  api:RequestClient<BackupRequests> & Parameters<typeof createStorageDirectory>[0];
  location:BackupLocation;disabled:boolean;
  select:(location:BackupLocation)=>void;manage:()=>void;
};
type Actions=ReturnType<typeof backupActions>;

function BackupReview({preview,actions}:{preview:BackupPreview;actions:Actions}) {
  const t=createTranslator();
  let dialog!:HTMLDialogElement;
  createEffect(()=>true,()=>{dialog.showModal();return ()=>dialog.close();});
  const keep=preview.canKeep;
  return <dialog class="settings backup-review" ref={dialog} aria-labelledby="review-backup" onCancel={event=>{event.preventDefault();actions.cancel();}}>
    <div class="backup-verified"><ShieldCheck/>{t("検証済みのバックアップ")}</div>
    <h2 id="review-backup">{backupDate(preview.id)}</h2>
    <dl>
      <div><dt>{t("会議")}</dt><dd>{preview.count}</dd></div>
      <div><dt>{t("プロジェクト")}</dt><dd>{preview.projects}</dd></div>
      <div><dt>{t("要約")}</dt><dd>{preview.summaries}</dd></div>
      <div><dt>{t("文字起こし")}</dt><dd>{preview.transcripts}</dd></div>
      <div><dt>{t("画像")}</dt><dd>{preview.images}</dd></div>
    </dl>
    {preview.projectConflict ? <p role="alert">{t(backupProjectConflict)}</p> :
      <p>{t("会議とプロジェクトを複製して追加します。既存の会議と予定の紐付けは変更しません。")}</p>}
    {keep && !preview.projectConflict && <small>{t("あとで復元する場合は、会議を追加せずにこの Mac に保管できます。")}</small>}
    <div class="actions">
      <button type="button" autofocus onClick={actions.cancel}>{t("キャンセル")}</button>
      {keep && <button type="button" onClick={()=>actions.keep(preview.ticket)}>{t("保管のみ")}</button>}
      <button type="button" class="primary" disabled={preview.projectConflict} onClick={()=>actions.restore(preview.ticket)}>{t("コピーとして復元")}</button>
    </div>
  </dialog>;
}

function SendBackup(props:{choices:Destination[];title:string;send:(location:RemoteLocation)=>void}) {
  const t=createTranslator();
  const [key,select]=createSignal("");
  const selected=()=>props.choices.find(item=>item.location===key());
  return <Show when={props.choices.length}><div class="backup-send">
    <select aria-label={t("コピーの送信先")} value={selected()?.location ?? ""} onChange={event=>select(event.currentTarget.value)}>
      <option value="" disabled>{t("コピーの送信先")}</option>
      <For each={props.choices}>{item=><option value={item.location}>{item.label}</option>}</For>
    </select>
    <Show when={selected()} keyed>{item=><Confirm disabled={false} label={t("コピーを送信")} run={()=>props.send(item.location)}
      message={t("{0} のコピーを暗号化せずに {1} へ送信しますか？",props.title,`${item.label} · ${item.path}`)}/>}</Show>
  </div></Show>;
}

function BackupRow(props:{file:BackupFile;selected?:Destination;choices:Destination[];actions:Actions}) {
  const {file,selected,actions}=props;
  const t=createTranslator();
  const [expanded,toggle]=createSignal(false);
  const {id}=file;
  const title=backupDate(file.name);
  return <li>
    <div class="backup-row">
      <button type="button" class="backup-name" aria-expanded={expanded() ? "true" : "false"} onClick={()=>toggle(value=>!value)}>
        <ChevronDown/><span>{title}</span>
      </button>
      <button type="button" onClick={()=>actions.inspect(selected ? {remote:{location:selected.location,id}} : {localId:id})}>
        <ArchiveRestore/>{t("復元内容を確認")}
      </button>
    </div>
    {expanded() && <div class="backup-options">
      <small>{file.name}</small>
      <div class="actions">
        {!selected && <>
          <Confirm disabled={false} label={t("書き出す…")} message={t("{0} のバックアップを暗号化していない .tar.gz ファイルとして書き出します。安全な保存先を選択してください。", title)} run={()=>actions.save(id)}/>
          <button type="button" onClick={()=>actions.show(id)}><FolderOpen/>{t("Finder で表示")}</button>
        </>}
        {selected && selected.location!=="drive" ? <Confirm disabled={false} label={t("完全に削除")} run={()=>actions.remove(id)}
          message={t("{0} を {1} から完全に削除しますか？この操作は取り消せません。",title,`${selected.label} · ${selected.path}`)}/>
          : <Confirm disabled={false} label={t("ゴミ箱へ移動")} message={t("{0} を{1}のゴミ箱へ移動しますか？",title,selected?.label ?? t("この Mac"))} run={()=>actions.remove(id)}/>}
      </div>
      {!selected && <SendBackup choices={props.choices} title={title} send={location=>actions.send(id,location)}/>}
    </div>}
  </li>;
}

export function BackupSettings(props:Props) {
  const directory=createStorageDirectory(props.api);
  const choices=createMemo(()=>destinations(directory.accounts(),directory.drive()));
  const selected=createMemo(()=>choices().find(item=>item.location===props.location));
  const key=()=>JSON.stringify([props.location,selected()]);
  return <Show when={key()} keyed>{_key=>
    <BackupHistory {...props} directory={directory} choices={choices()} selected={selected()}/>}
  </Show>;
}

function BackupHistory(props:Props & {directory:ReturnType<typeof createStorageDirectory>;choices:Destination[];selected?:Destination}) {
  const t=createTranslator();
  const {api,directory,manage}=props;
  const {location,selected}=untrack(()=>({location:props.location,selected:props.selected}));
  const unavailable=location!=="mac" && !selected;
  const loading=()=>location==="drive" ? !directory.checked() : !directory.accounts() && !directory.storageError();
  const Icon=location==="mac" ? HardDrive : location==="drive" ? Cloud : Database;
  const [state,display]=createSignal<BackupState>({});
  const actions=backupActions(api,location,display);
  const busy=()=>state().busy;
  createEffect(()=>!props.disabled && !unavailable,ready=>{if (ready) actions.reload();});
  onCleanup(actions.dispose);
  return <fieldset class="details backup-settings" disabled={props.disabled}>
    <legend>{t("会議のバックアップ")}</legend>
    <div data-setting="backups.destination" class="backup-target">
      <div class="backup-target-heading"><span>{t("保存先")}</span>
        <button type="button" class="quiet" disabled={!!busy()} onClick={manage}><Settings2/>{t("保存場所を管理")}</button></div>
      <div class="backup-destination">
        <Icon aria-hidden="true"/>
        <select aria-label={t("保存先")} disabled={!!busy()} value={location} onChange={event=>{
          const next=event.currentTarget.value;
          const option=props.choices.find(item=>item.location===next);
          if (next==="mac") props.select("mac");
          else if (option) props.select(option.location);
        }}>
          <option value="mac">{t("この Mac のみ")}</option>
          {unavailable && <option value={location} disabled selected>{t(loading() ? "確認中…" : "接続を確認してください")}</option>}
          <For each={props.choices}>{item=><option value={item.location} selected={item.location===location}>{item.label}</option>}</For>
        </select>
      </div>
      {location==="mac" ? <small>{t("バックアップはこの Mac にのみ保存されます。")}</small>
        : selected ? <small class="backup-path" dir="ltr">{selected.label}<br/>{selected.path}</small>
        : !loading() && <small role="alert">{t("保存場所が変更されました。もう一度選択してください。")}</small>}
    </div>
    <Show when={directory.storageError()}><div role="alert">{directory.storageError()} <button type="button" disabled={!!busy()} onClick={directory.reload}>{t("再試行")}</button></div></Show>
    <Show when={directory.googleError()}><div role="alert">{directory.googleError()} <button type="button" disabled={!!busy()} onClick={directory.checkDrive}>{t("再試行")}</button></div></Show>
    <p>{t("会議、予定の招待先、メモ、画像、プロジェクト、要約・文字起こしの履歴を保存します。音声、チャット、Bot、設定、接続情報は含みません。")}</p>
    <fieldset class="backup-controls" disabled={!!busy()}>
      <div class="actions">
        {location!=="mac" ? <Confirm disabled={unavailable} label={t("バックアップを作成")} message={t("会議のバックアップを暗号化せずに {0} へ送信しますか？",selected ? `${selected.label} · ${selected.path}` : "")} run={actions.create}/>
          : <button type="button" class="primary" onClick={actions.create}><Archive/>{t("バックアップを作成")}</button>}
        <button type="button" onClick={()=>actions.inspect({})}><FileArchive/>{t("ファイルから読み込む…")}</button>
      </div>
      <div class="backup-heading">
        <h3><History/>{t("保存済みのバックアップ")}{state().files && <span>{String(state().files?.length)}</span>}</h3>
        <button type="button" class="quiet" disabled={unavailable} onClick={actions.reload}><RefreshCw/>{t("一覧を更新")}</button>
      </div>
      <Show when={state().files?.length===0 && !busy() && !state().error}><div class="backup-empty"><Archive/>{t("この保存先にはまだバックアップがありません。")}</div></Show>
      <Show when={!unavailable && state().files?.length}><ul><For each={state().files}>{file=>
        <BackupRow file={file} selected={selected} choices={props.choices} actions={actions}/>}</For></ul></Show>
    </fieldset>
    <Show when={busy()}>{operation=><div role="status"><progress/>{t(operation().message)}
      <Show when={operation().cancelable}><button type="button" onClick={actions.cancel}>{t("中止")}</button></Show></div>}</Show>
    <Show when={state().result}><div role="status"><Check/>{state().result}</div></Show>
    <Show when={state().error}><div role="alert">{state().error}</div></Show>
    <Show when={state().preview} keyed>{preview=><BackupReview preview={preview} actions={actions}/>}</Show>
  </fieldset>;
}
