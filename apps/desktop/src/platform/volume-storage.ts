import { backupGeneration, type BackupFile, type RemoteBackups } from "../contract/backups";
import { validVolumeOwner, volumeDirectory, volumeHost, volumeNamespace, type VolumeLocation } from "../contract/volume";
import { archiveLimit, saveArchive, transferError } from "./backup-archive";

export { checkedVolumeChange, volumeHost } from "../contract/volume";

type Request = (path:string,init?:RequestInit)=>Promise<Response>;
type Owner = Pick<VolumeLocation,"userId"|"owner">;
type Page = {contents?:{path:string;is_directory?:boolean}[];next_page_token?:string};
const volumes="/api/2.1/unity-catalog/volumes";

export class VolumeError extends Error {
  constructor(readonly code:"account"|"owner"|"access"|"duplicate"|"missing"|"changed") { super(code); }
}

function successful(response:Response) {
  if (response.status===401 || response.status===403) throw new VolumeError("access");
  if (!response.ok) throw transferError();
  return response;
}

export async function volumeOwner(request:Request,expected?:Owner):Promise<Owner> {
  const response=successful(await request("/api/2.0/preview/scim/v2/Me"));
  const {id,userName,active}=await response.json() as {id:string;userName:string;active?:boolean};
  const userId=typeof id==="string" && id.split("@",1)[0];
  if (active===false || !userId || !validVolumeOwner(userId,userName) ||
    (expected && (expected.userId!==userId || expected.owner.toLowerCase()!==userName.toLowerCase()))) {
    throw new VolumeError("account");
  }
  return {userId,owner:userName};
}

export class VolumeBackups implements RemoteBackups {
  private readonly directory:string;
  private readonly encoded:string;

  constructor(private location:VolumeLocation,private request:Request,private signal:AbortSignal) {
    if (!volumeHost(location.key)) throw new VolumeError("changed");
    this.directory=volumeDirectory(location);
    this.encoded=this.directory.split("/").map(encodeURIComponent).join("/");
  }

  private send(path:string,init?:RequestInit) {
    this.signal.throwIfAborted();
    return this.request(path,{...init,signal:this.signal,redirect:"error"});
  }

  private async ownedVolume(create:boolean) {
    const {userId,owner}=await volumeOwner(path=>this.send(path),this.location);
    const {catalog,schema}=volumeNamespace(this.location.namespace)!;
    const name=`user_data_${userId}`;
    const url=`${volumes}/${encodeURIComponent(`${catalog}.${schema}.${name}`)}`;
    let response=await this.send(url);
    if (response.status===404) {
      if (!create) return false;
      const created=await this.send(volumes,{method:"POST",headers:{"Content-Type":"application/json"},
        body:JSON.stringify({catalog_name:catalog,schema_name:schema,name,volume_type:"MANAGED"})});
      if (created.status!==409) successful(created);
      response=await this.send(url);
    }
    const volume=await successful(response).json() as {volume_type?:string;owner?:string};
    if (volume.volume_type!=="MANAGED" || volume.owner?.toLowerCase()!==owner.toLowerCase()) throw new VolumeError("owner");
    return true;
  }

  async list() {
    if (!await this.ownedVolume(false)) return [];
    const files=new Map<string,BackupFile>();
    const seen=new Set<string>();
    let query="";
    for (;;) {
      const response=await this.send(`/api/2.0/fs/directories${this.encoded}${query}`);
      if (response.status===404 && !query) return [];
      const page=await successful(response).json() as Page;
      if (page.contents!==undefined && !Array.isArray(page.contents)) throw transferError();
      for (const entry of page.contents ?? []) {
        if (entry?.is_directory || typeof entry?.path!=="string" || !entry.path.startsWith(`${this.directory}/`) || !entry.path.endsWith(".tar.gz")) continue;
        const id=entry.path.slice(this.directory.length+1,-7);
        if (backupGeneration.test(id)) files.set(id,{id,name:`${id}.tar.gz`});
        if (files.size>10_000) throw transferError();
      }
      const token=page.next_page_token;
      if (!token) break;
      if (typeof token!=="string" || seen.has(token) || seen.size>=100) throw transferError();
      seen.add(token);
      query=`?page_token=${encodeURIComponent(token)}`;
    }
    return [...files.values()].sort((left,right)=>right.id.localeCompare(left.id));
  }

  async upload(id:string,path:string) {
    const file=Bun.file(path);
    if (typeof id!=="string" || !backupGeneration.test(id) || !file.size || file.size>archiveLimit) throw transferError();
    await this.ownedVolume(true);
    successful(await this.send(`/api/2.0/fs/directories${this.encoded}`,{method:"PUT"}));
    const response=await this.send(`/api/2.0/fs/files${this.encoded}/${id}.tar.gz?overwrite=false`,{
      method:"PUT",headers:{"Content-Type":"application/octet-stream"},body:file,
    });
    if (response.status===409) throw new VolumeError("duplicate");
    successful(response);
  }

  private async target(id:string) {
    if (typeof id!=="string" || !backupGeneration.test(id) || !(await this.list()).some(file=>file.id===id)) throw new VolumeError("missing");
    return `/api/2.0/fs/files${this.encoded}/${id}.tar.gz`;
  }

  async download(id:string,path:string) {
    await saveArchive(successful(await this.send(await this.target(id))),path,this.signal);
  }

  async remove(id:string) {
    successful(await this.send(await this.target(id),{method:"DELETE"}));
  }
}
