import type { Request } from "./request";
import type { VolumeKey } from "./volume";

export const backupProjectConflict = "複数のプロジェクトに所属する会議があるため、このバージョンでは復元できません。旧バージョンで別の環境に復元し、各会議の所属先を1つにしてから、もう一度バックアップを書き出してください。";
export const backupChanged = "データが変更されました。変更が落ち着いてからもう一度お試しください。";
export const backupGeneration = /^\d{13}-[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}$/;

export type BackupFile = {id:string;name:string};
export type BackupContents = {count:number;projects:number;images:number;summaries:number;transcripts:number};
export type BackupPreview = BackupContents & {ticket:string;id:string;canKeep:boolean;projectConflict:boolean};
export type RemoteLocation = "drive" | VolumeKey;
export type BackupLocation = "mac" | RemoteLocation;
export type BackupSource = {localId?:string;remote?:never} | {remote:{location:RemoteLocation;id:string};localId?:never};
export type RemoteBackups = {
  list():Promise<BackupFile[]>;
  upload(id:string,path:string):Promise<void>;
  download(id:string,path:string):Promise<void>;
  remove(id:string):Promise<void>;
};
export type BackupRequests = {
  backups: Request<{},string[]>;
  backup: Request<{},string>;
  exportBackup: Request<{id:string},boolean>;
  showBackup: Request<{id:string}>;
  trashBackup: Request<{id:string}>;
  remoteBackups: Request<{location:RemoteLocation},BackupFile[]>;
  uploadBackup: Request<{location:RemoteLocation;localId?:string}>;
  removeRemoteBackup: Request<{location:RemoteLocation;id:string}>;
  inspectBackup: Request<BackupSource,BackupPreview|null>;
  keepBackup: Request<{ticket:string}>;
  importBackup: Request<{ticket:string},number>;
  cancelBackup: Request<{}>;
};
