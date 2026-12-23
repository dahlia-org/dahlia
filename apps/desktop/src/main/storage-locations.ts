import type { Handlers } from "../contract/request";
import { checkedVolumeChange, volumeHost, type StorageAccount, type StorageRequests, type VolumeChange } from "../contract/volume";
import type { PreferenceStore } from "../storage/preferences";

type Services = {
  preferences:PreferenceStore;
  accounts:()=>Promise<StorageAccount[]>;
  change:(input:VolumeChange)=>Promise<void>;
  cancelSignIn:()=>void;
  cancelBackup:()=>void;
  signOut:(host:string)=>Promise<void>;
  changed:()=>void;
};

export function storageLocations(services:Services) {
  let editing=false;
  let revision=0;

  async function update(host:string,action:()=>Promise<void>) {
    if (editing) throw new Error("別の接続操作が進行中です。");
    editing=true;
    revision++;
    try {
      services.cancelBackup();
      await action();
      if (volumeHost(services.preferences.read().backupLocation)===host) {
        services.preferences.edit(settings=>({next:{...settings,backupLocation:"mac"},agents:[],result:undefined}));
        services.changed();
      }
    } finally { editing=false; }
  }

  const requests:Handlers<StorageRequests>={
    storageAccounts:services.accounts,
    changeVolume:input=>{
      const change=checkedVolumeChange(input);
      return update(change.host,()=>services.change(change));
    },
    cancelVolumeSignIn:services.cancelSignIn,
  };
  return {
    requests,
    signOut:(host:string)=>update(host,()=>services.signOut(host)),
    async check(location:string) {
      const current=revision;
      const host=volumeHost(location);
      const available=!editing && host && (await services.accounts()).some(account=>account.host===host && account.volume?.key===location);
      return ()=>{
        if (!available || editing || revision!==current) throw new Error("保存場所が変更されました。もう一度選択してください。");
      };
    },
  };
}
