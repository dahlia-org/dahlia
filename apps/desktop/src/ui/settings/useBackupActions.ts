import { useEffect, useRef, useState } from "react";
import type { BackupFile, BackupLocation, BackupPreview, BackupRequests, BackupSource, RemoteLocation } from "../../contract/backups";
import type { RequestClient } from "../../contract/request";
import { requestError, translate, type Message } from "../language";

type Operation = {message:Message; cancelable?:boolean; refresh?:boolean};
type Result = string | BackupPreview | null | void;

export function useBackupActions(api:RequestClient<BackupRequests>, location:BackupLocation, ready:boolean) {
  const remote=location!=="mac";
  const [files,setFiles]=useState<BackupFile[]>();
  const [preview,setPreview]=useState<BackupPreview>();
  const [busy,setBusy]=useState<Operation>();
  const [result,setResult]=useState("");
  const [error,setError]=useState("");
  const generation=useRef(0);
  const canceled=useRef(0);

  function cancel() {
    canceled.current=generation.current;
    setPreview(undefined);
    if (busy) setBusy({message:"中止しています…"});
    void api.cancelBackup({}).catch(reason=>setError(requestError(reason)));
  }

  async function perform(operation:Operation,task?:()=>Promise<Result>) {
    const request=++generation.current;
    setBusy(operation);
    setError("");
    setResult("");
    setPreview(undefined);
    try {
      const response=await task?.();
      if (request!==generation.current) return;
      if (typeof response==="string") setResult(response);
      if (request===canceled.current) return;
      if (response && typeof response!=="string") setPreview(response);
      if (operation.refresh) {
        setBusy({message:"一覧を取得中…",cancelable:remote});
        const rows=remote ? await api.remoteBackups({location}) : (await api.backups({})).map(id=>({id,name:id}));
        if (request===generation.current && request!==canceled.current) setFiles(rows);
      }
    } catch (reason) {
      if (request===generation.current && request!==canceled.current) setError(requestError(reason));
    } finally { if (request===generation.current) setBusy(undefined); }
  }

  function reload() {
    if (ready) void perform({message:"一覧を取得中…",refresh:true,cancelable:remote});
  }

  useEffect(()=>{
    setBusy(undefined); setResult(""); setError(""); setFiles(undefined); setPreview(undefined);
    reload();
    return ()=>{
      generation.current++;
      void api.cancelBackup({}).catch(()=>{});
    };
  },[api,location,ready]);

  return {
    files,preview,busy,result,error,cancel,reload,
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
