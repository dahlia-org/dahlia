import type { BackupFile, BackupLocation, BackupPreview, BackupRequests, BackupSource, RemoteLocation } from "../../contract/backups";
import type { RequestClient } from "../../contract/request";
import { requestError, translate, type Message } from "../language-core";

type Operation = {message:Message; cancelable?:boolean; refresh?:boolean};
type Result = string | BackupPreview | null | void;

export type BackupState={files?:BackupFile[];preview?:BackupPreview;busy?:Operation;result?:string;error?:string};

export function backupActions(api:RequestClient<BackupRequests>,location:BackupLocation,display:(state:BackupState)=>void) {
  const remote=location!=="mac";
  let state:BackupState={},generation=0,canceled=0;
  function patch(change:BackupState) {
    state={...state,...change};
    display(state);
  }

  function cancel() {
    canceled=generation;
    const request=generation;
    patch({preview:undefined,busy:state.busy ? {message:"中止しています…"} : undefined});
    void api.cancelBackup({}).catch(reason=>{if (generation===request) patch({error:requestError(reason)});});
  }

  async function perform(operation:Operation,task?:()=>Promise<Result>) {
    if (state.busy) return;
    const request=++generation;
    patch({busy:operation,error:"",result:"",preview:undefined});
    try {
      const response=await task?.();
      if (request!==generation) return;
      if (typeof response==="string") patch({result:response});
      if (request===canceled) return;
      if (response && typeof response!=="string") patch({preview:response});
      if (operation.refresh) {
        patch({busy:{message:"一覧を取得中…",cancelable:remote}});
        const rows=remote ? await api.remoteBackups({location}) : (await api.backups({})).map(id=>({id,name:id}));
        if (request===generation && request!==canceled) patch({files:rows});
      }
    } catch (reason) {
      if (request===generation && request!==canceled) patch({error:requestError(reason)});
    } finally { if (request===generation) patch({busy:undefined}); }
  }

  function reload() {
    void perform({message:"一覧を取得中…",refresh:true,cancelable:remote});
  }

  return {
    cancel,reload,
    dispose() {
      generation++;
      if (state.busy || state.preview) void api.cancelBackup({}).catch(()=>{});
      state={};
    },
    inspect:(source:BackupSource)=>perform({message:"バックアップを検証中…",cancelable:true},()=>api.inspectBackup(source)),
    create:()=>perform({message:"作成中…",refresh:true,cancelable:true},async()=>{
      if (remote) await api.uploadBackup({location}); else await api.backup({});
      return translate("バックアップを作成しました。");
    }),
    send:(localId:string,destination:RemoteLocation)=>perform({message:"送信中…",cancelable:true},async()=>{
      await api.uploadBackup({location:destination,localId});
      return translate("バックアップのコピーを送信しました。");
    }),
    show:(id:string)=>perform({message:"表示中…"},()=>api.showBackup({id})),
    save:(id:string)=>perform({message:"書き出し中…",cancelable:true},async()=>{
      if (await api.exportBackup({id})) return translate("バックアップを書き出しました。");
    }),
    remove:(id:string)=>perform({message:remote && location!=="drive" ? "削除中…" : "移動中…",refresh:true},async()=>{
      if (remote) await api.removeRemoteBackup({location,id}); else await api.trashBackup({id});
      return remote && location!=="drive" ? translate("バックアップを削除しました。") : translate("ゴミ箱へ移動しました。");
    }),
    keep:(ticket:string)=>perform({message:"保管中…",refresh:true},async()=>{
      await api.keepBackup({ticket});
      return translate("この Mac に保管しました。会議は追加していません。");
    }),
    restore:(ticket:string)=>perform({message:"復元中…"},async()=>
      translate("{0} 件の会議を追加しました。",await api.importBackup({ticket}))),
  };
}
