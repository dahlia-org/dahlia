import { isGateway } from "./gateway";
import type { Request } from "./request";

export type VolumeKey = `volume:${string}:${string}`;
export type VolumeLocation = {
  key:VolumeKey;
  namespace:string;
  owner:string;
  userId:string;
};
export type StorageAccount = {host:string; volume?:VolumeLocation};
export type VolumeChange = {host:string; previous:VolumeKey|null; namespace:string|null};
export type StorageRequests = {
  storageAccounts:Request<{},StorageAccount[]>;
  changeVolume:Request<VolumeChange>;
  cancelVolumeSignIn:Request<{}>;
};

export function volumeHost(value:unknown) {
  if (typeof value!=="string") return;
  const [kind,host,key,...rest]=value.split(":");
  if (kind==="volume" && host && isGateway(host) && key && /^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/.test(key) && !rest.length) return host;
}

export function volumeNamespace(value:unknown) {
  if (typeof value!=="string") return;
  const names=value.trim().split(".");
  if (names.length!==2 || names.some(name=>!name || Array.from(name).length>255 || /[\s/`\\%?#\p{Cc}\p{Cf}]/u.test(name))) return;
  return {catalog:names[0]!,schema:names[1]!};
}

export function validVolumeOwner(userId:unknown,owner:unknown) {
  return typeof userId==="string" && /^\d{1,32}$/.test(userId) && typeof owner==="string" && !!owner.trim() &&
    owner.length<=320 && !/[\p{Cc}\p{Cf}]/u.test(owner);
}

export function volumeDirectory(location:VolumeLocation) {
  const names=volumeNamespace(location.namespace);
  if (!names || !validVolumeOwner(location.userId,location.owner)) throw new Error("Databricks の保存場所を確認してください。");
  return `/Volumes/${names.catalog}/${names.schema}/user_data_${location.userId}/backup`;
}

export function checkedVolumeChange(change:VolumeChange):VolumeChange {
  const {host,previous,namespace}=change;
  if (!isGateway(host) || (previous!==null && volumeHost(previous)!==host) || (namespace===null && !previous)) {
    throw new Error("Databricks の保存場所を確認してください。");
  }
  if (namespace!==null && !volumeNamespace(namespace)) throw new Error("catalog.schema の形式で入力してください。");
  return {host,previous,namespace:namespace?.trim() ?? null};
}
