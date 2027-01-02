import type { RemoteLocation } from "../../contract/backups";
import { volumeDirectory, type StorageAccount } from "../../contract/volume";
import { language } from "../language-core";

export type Destination={location:RemoteLocation;label:string;path:string};

export function destinations(accounts:StorageAccount[]|undefined,drive?:string):Destination[] {
  const available:Destination[]=[];
  if (drive) available.push({location:"drive",label:drive==="Google Drive" ? drive : `Google Drive · ${drive}`,path:"Dahlia Bun / backup"});
  for (const {host,volume} of accounts ?? []) {
    if (volume) available.push({location:volume.key,label:`${host} · ${volume.owner}`,path:volumeDirectory(volume)});
  }
  return available;
}

export function backupDate(name:string) {
  if (!/^\d{13}-[a-f0-9-]{36}(?:\.tar\.gz)?$/.test(name)) return name;
  return new Date(Number(name.slice(0,13))).toLocaleString(language(),{dateStyle:"medium",timeStyle:"medium"});
}
