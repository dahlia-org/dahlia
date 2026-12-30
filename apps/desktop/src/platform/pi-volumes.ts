import type { BackupFile, RemoteBackups } from "../contract/backups";
import { isGateway } from "../contract/gateway";
import { checkedVolumeChange, volumeDirectory, volumeHost, type StorageAccount, type VolumeChange, type VolumeKey } from "../contract/volume";

type Invoke=(input:object,signal:AbortSignal,options:{beforeSend:()=>void;delta?:(url:string)=>void})=>Promise<unknown>;
const errors:Record<string,string>={
  account:"AI 接続と同じ Databricks アカウントで保存場所に接続してください。",
  access:"Databricks の保存場所とアクセス権を確認してください。",
  owner:"自分が所有するマネージドボリュームだけを使用できます。",
  duplicate:"同名のバックアップがあります。",
  missing:"バックアップが見つかりません。",
  changed:"保存場所が変更されました。もう一度選択してください。",
};

function checkResult(value:unknown) {
  if (value==="ok") return;
  if (typeof value==="string" && Object.hasOwn(errors,value)) throw new Error(errors[value]);
  throw new Error("Databricks の保存場所に接続できません。接続と権限を確認してください。");
}

export class PiVolumes {
  private changeInProgress?:AbortController;
  private connection=new AbortController();

  constructor(private invoke:Invoke,private guard:()=>()=>void, private gatewayBusy=()=>false) {}

  requireIdle() {
    if (this.changeInProgress) throw new Error("別の接続操作が進行中です。");
  }

  invalidate() {
    this.requireIdle();
    this.connection.abort();
    this.connection=new AbortController();
  }

  async accounts() {
    const check=this.guard();
    const result=await this.invoke({listStorage:true},AbortSignal.timeout(30_000),{beforeSend:check});
    check();
    if (!Array.isArray(result)) throw new Error("接続を確認できません。");
    const accounts:StorageAccount[]=[];
    for (const account of result) {
      if (!isGateway(account?.host)) throw new Error("接続を確認できません。");
      const {host,volume}=account;
      if (volume!==undefined) {
        if (volumeHost(volume?.key)!==host) throw new Error(errors.changed);
        volumeDirectory(volume);
      }
      accounts.push({host,volume});
    }
    return accounts;
  }

  cancel() { this.changeInProgress?.abort(); }

  async change(input:VolumeChange,open:(url:string)=>void) {
    const {host,previous,namespace}=checkedVolumeChange(input);
    if (this.gatewayBusy()) throw new Error("別の接続操作が進行中です。");
    const check=this.guard();
    this.invalidate();
    const controller=this.changeInProgress=new AbortController();
    try {
      const signal=AbortSignal.any([controller.signal,AbortSignal.timeout(190_000)]);
      const result=await this.invoke({gateway:"volume",host,operation:{action:"change",previous,namespace}},signal,
        {beforeSend:check,delta:previous===null ? open : undefined});
      check();
      checkResult(result);
    } finally { this.changeInProgress=undefined; }
  }

  backups(location:VolumeKey,abort:AbortSignal):RemoteBackups {
    const host=volumeHost(location);
    if (!host || this.changeInProgress) throw new Error(errors.changed);
    const check=this.guard();
    const signal=AbortSignal.any([abort,this.connection.signal,AbortSignal.timeout(610_000)]);
    const run=async(action:string,file?:string,path?:string)=>{
      signal.throwIfAborted();
      const result=await this.invoke({gateway:"volume",host,operation:{action,location,file,path}},signal,{beforeSend:check});
      signal.throwIfAborted();
      check();
      return result;
    };
    return {
      list:async()=>{
        const files=await run("list");
        if (!Array.isArray(files)) { checkResult(files); throw new Error("接続を確認できません。"); }
        return files as BackupFile[];
      },
      upload:async(id,path)=>checkResult(await run("upload",id,path)),
      download:async(id,path)=>checkResult(await run("download",id,path)),
      remove:async id=>checkResult(await run("remove",id)),
    };
  }
}
