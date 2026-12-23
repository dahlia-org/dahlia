import { join } from "node:path";
import type { Handlers } from "../contract/request";
import type { BackupPreview, BackupRequests, RemoteBackups, RemoteLocation } from "../contract/backups";
import { volumeHost, type VolumeKey } from "../contract/volume";
import { DriveBackups } from "../platform/drive";
import { publishBackup, runArchive, saveArchive, stageLocalBackup } from "../platform/backup-archive";
import { exportDirectory } from "../platform/export";
import type { GoogleClient } from "../platform/google";
import type { LocalBackups } from "../storage/backups";

type Transfer = ReturnType<LocalBackups["transfer"]>;
type Services = {
  root:string; helper:string; local:LocalBackups; idle:()=>void; google:()=>Promise<GoogleClient>;
  volume?:(location:VolumeKey,signal:AbortSignal)=>RemoteBackups;
  choose:()=>Promise<string|undefined>; chooseDirectory:()=>Promise<string[]>;
  show:(path:string)=>void; trash:(path:string)=>boolean;
  restored?: () => void;
};

export function backupRequests({root,helper,local,idle,google,volume,choose,chooseDirectory,show,trash,restored}:Services): Handlers<BackupRequests> {
  let controller=new AbortController();
  let pending:(Transfer & BackupPreview & {identity:string})|undefined;
  function cancel() {
    controller.abort();
    pending?.dispose();
    pending=undefined;
  }
  function begin() {
    cancel();
    controller=new AbortController();
    return controller.signal;
  }
  function whileIdle(signal:AbortSignal) {
    return ()=>{signal.throwIfAborted();idle();};
  }
  function take(ticket:string,keep=false) {
    if (!pending || pending.ticket!==ticket || (keep && !pending.canKeep)) throw new Error("もう一度バックアップを選択してください。");
    const transfer=pending;
    pending=undefined;
    try { idle(); } catch (error) { transfer.dispose(); throw error; }
    return transfer;
  }
  async function remoteStore(location:RemoteLocation,signal:AbortSignal):Promise<RemoteBackups> {
    signal.throwIfAborted();
    if (location!=="drive") {
      if (!volume || !volumeHost(location)) throw new Error("バックアップの保存先を選択してください。");
      return volume(location,signal);
    }
    const client=await google();
    signal.throwIfAborted();
    return new DriveBackups(client,signal);
  }
  function localPath(id:string) {
    if (!local.list().includes(id)) throw new Error("バックアップが見つかりません。");
    return join(root,"Backups",id);
  }
  async function pack(directory:string,signal:AbortSignal,localId?:string) {
    const check=whileIdle(signal);
    if (localId!==undefined) {
      await stageLocalBackup(localPath(localId),directory,check);
      await local.inspect(directory,check,localId);
    }
    const id=localId ?? await local.writeSnapshot(directory,check);
    check();
    await runArchive(helper,"pack-backup",directory,signal);
    check();
    return id;
  }
  return {
    backups:()=>local.list(),
    backup:()=>{ idle(); return local.create(whileIdle(begin())); },
    async exportBackup({id}) {
      idle();
      const signal=begin();
      const check=whileIdle(signal);
      const destination=exportDirectory(await chooseDirectory());
      check();
      if (!destination) return false;
      const transfer=local.transfer();
      try {
        await pack(transfer.directory,signal,id);
        await publishBackup(join(transfer.directory,"backup.tar.gz"),destination,id,signal);
        return true;
      } finally { transfer.dispose(); }
    },
    showBackup:({id})=>show(localPath(id)),
    trashBackup:({id})=>{ if (!trash(localPath(id))) throw new Error("ゴミ箱へ移動できませんでした。"); },
    remoteBackups:async({location})=> (await remoteStore(location,begin())).list(),
    removeRemoteBackup:async({location,id})=> (await remoteStore(location,begin())).remove(id),
    async uploadBackup({location,localId}) {
      idle();
      const signal=begin();
      const storage=await remoteStore(location,signal);
      whileIdle(signal)();
      const transfer=local.transfer();
      try {
        const id=await pack(transfer.directory,signal,localId);
        await storage.upload(id,join(transfer.directory,"backup.tar.gz"));
      } finally { transfer.dispose(); }
    },
    async inspectBackup({remote,localId}) {
      idle();
      if (remote!==undefined && localId!==undefined) throw new Error("もう一度バックアップを選択してください。");
      const signal=begin();
      const check=whileIdle(signal);
      const transfer=local.transfer();
      const destination=join(transfer.directory,"backup.tar.gz");
      try {
        if (localId!==undefined) await stageLocalBackup(localPath(localId),transfer.directory,check);
        else {
          if (remote!==undefined) await (await remoteStore(remote.location,signal)).download(remote.id,destination);
          else {
            const path=await choose();
            check();
            if (!path) return null;
            await saveArchive(new Response(Bun.file(path)),destination,signal);
          }
          await runArchive(helper,"unpack-backup",transfer.directory,signal);
        }
        check();
        const expected=remote && remote.location!=="drive" ? remote.id : localId;
        const {identity,...contents}=await local.inspect(transfer.directory,check,expected);
        check();
        const canKeep=localId===undefined && !local.list().includes(contents.id);
        const preview={ticket:crypto.randomUUID(),canKeep,...contents};
        pending={...transfer,...preview,identity};
        return preview;
      } finally { if (pending?.directory!==transfer.directory) transfer.dispose(); }
    },
    keepBackup({ticket}) {
      const transfer=take(ticket,true);
      return local.keep(transfer.directory,transfer.id,transfer.identity,whileIdle(controller.signal)).finally(transfer.dispose);
    },
    importBackup({ticket}) {
      const transfer=take(ticket);
      return local.restoreFrom(transfer.directory,transfer.id,whileIdle(controller.signal),transfer.identity)
        .then(count=>{restored?.();return count;}).finally(transfer.dispose);
    },
    cancelBackup:cancel,
  };
}
