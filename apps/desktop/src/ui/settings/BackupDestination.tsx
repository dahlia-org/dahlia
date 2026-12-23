import { Cloud, Database, HardDrive, Settings2 } from "lucide-react";
import { useState } from "react";
import type { BackupLocation, RemoteLocation } from "../../contract/backups";
import { volumeDirectory, type StorageAccount } from "../../contract/volume";
import { ConfirmButton } from "../ConfirmButton";
import { translate } from "../language";

export type Destination={location:RemoteLocation;label:string;path:string};

export function destinations(accounts:StorageAccount[]|undefined,drive?:string):Destination[] {
  const available:Destination[]=[];
  if (drive) available.push({location:"drive",label:drive==="Google Drive" ? drive : `Google Drive · ${drive}`,path:"Dahlia Bun / backup"});
  for (const {host,volume} of accounts ?? []) {
    if (volume) available.push({location:volume.key,label:`${host} · ${volume.owner}`,path:volumeDirectory(volume)});
  }
  return available;
}

type Props={
  choices:Destination[]; location:BackupLocation; loading:boolean; busy:boolean;
  select:(location:BackupLocation)=>void; manage:()=>void;
};

export function BackupDestination({choices,location,loading,busy,select,manage}:Props) {
  const selected=choices.find(choice=>choice.location===location);
  const Icon=location==="mac" ? HardDrive : location==="drive" ? Cloud : Database;
  return <div data-setting="backups.destination" className="backup-target">
    <div className="backup-target-heading"><span>{translate("保存先")}</span>
      <button type="button" className="quiet" disabled={busy} onClick={manage}><Settings2/>{translate("保存場所を管理")}</button></div>
    <div className="backup-destination">
      <Icon aria-hidden/>
      <select aria-label={translate("保存先")} disabled={busy} value={location} onChange={event=>{
        const value=event.target.value;
        if (value==="mac") return select(value);
        const option=choices.find(choice=>choice.location===value);
        if (option) select(option.location);
      }}>
        <option value="mac">{translate("この Mac のみ")}</option>
        {location!=="mac" && !selected && <option value={location} disabled>{translate(loading ? "確認中…" : "接続を確認してください")}</option>}
        {choices.map(choice=><option key={choice.location} value={choice.location}>{choice.label}</option>)}
      </select>
    </div>
    {location==="mac" ? <small>{translate("バックアップはこの Mac にのみ保存されます。")}</small>
      : selected ? <small className="backup-path" dir="ltr">{selected.label}<br/>{selected.path}</small>
      : !loading && <small role="alert">{translate("保存場所が変更されました。もう一度選択してください。")}</small>}
  </div>;
}

export function SendBackup({choices,title,send}:{choices:Destination[];title:string;send:(location:RemoteLocation)=>void}) {
  const [key,setKey]=useState("");
  const selected=choices.find(choice=>choice.location===key);
  if (!choices.length) return null;
  return <div className="backup-send">
    <select aria-label={translate("コピーの送信先")} value={selected?.location ?? ""} onChange={event=>setKey(event.target.value)}>
      <option value="" disabled>{translate("コピーの送信先")}</option>
      {choices.map(choice=><option key={choice.location} value={choice.location}>{choice.label}</option>)}
    </select>
    {selected && <ConfirmButton key={selected.location} label={translate("コピーを送信")} accept={()=>send(selected.location)}
      message={translate("{0} のコピーを暗号化せずに {1} へ送信しますか？",title,`${selected.label} · ${selected.path}`)}/>}
  </div>;
}
