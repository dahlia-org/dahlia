import type { BackupFile } from "../contract/backups";
import type { GoogleClient } from "./google";
import { archiveLimit, saveArchive, transferError } from "./backup-archive";

const endpoint="/drive/v3/files";
const folderType="application/vnd.google-apps.folder";

function fileId(id:string) {
  if (typeof id!=="string" || !/^[\w-]+$/.test(id)) throw transferError();
  return id;
}

export class DriveBackups {
  constructor(private client:GoogleClient,private signal:AbortSignal) {}

  private async request(path:string,init?:RequestInit) {
    this.signal.throwIfAborted();
    return this.client.request(path,{...init,signal:this.signal});
  }

  private async files(parent:string,query:string) {
    const result:BackupFile[]=[];
    const params=new URLSearchParams({q:`'${fileId(parent)}' in parents and trashed = false and ${query}`,
      spaces:"drive",fields:"nextPageToken,incompleteSearch,files(id,name)",pageSize:"1000"});
    do {
      const page=await (await this.request(`${endpoint}?${params}`)).json() as {files:BackupFile[];nextPageToken?:string;incompleteSearch?:boolean};
      if (page.incompleteSearch || !Array.isArray(page.files)) throw transferError();
      for (const item of page.files) result.push({id:fileId(item.id),name:item.name});
      if (!page.nextPageToken) break;
      params.set("pageToken",page.nextPageToken);
    } while (true);
    return result;
  }

  private async folder(create:boolean) {
    let parent="root";
    for (const name of ["Dahlia Bun","backup"]) {
      const matches=await this.files(parent,`mimeType = '${folderType}' and name = '${name}'`);
      if (matches.length>1) throw new Error(`Google Drive に ${name} フォルダが複数あります。`);
      if (matches[0]) parent=matches[0].id;
      else if (!create) return;
      else {
        const response=await this.request(endpoint,{method:"POST",headers:{"Content-Type":"application/json"},
          body:JSON.stringify({name,parents:[parent],mimeType:folderType})});
        parent=fileId((await response.json() as {id:string}).id);
      }
    }
    return parent;
  }

  async list() {
    const parent=await this.folder(false);
    if (!parent) return [];
    return (await this.files(parent,`mimeType != '${folderType}'`))
      .filter(item=>item.name.endsWith(".tar.gz")).sort((left,right)=>right.name.localeCompare(left.name));
  }

  async upload(id:string,path:string) {
    const name=`${id}.tar.gz`;
    if (!/^[0-9a-f-]+\.tar\.gz$/.test(name)) throw transferError();
    const file=Bun.file(path);
    if (!file.size || file.size>archiveLimit) throw transferError();
    const parent=(await this.folder(true))!;
    if ((await this.files(parent,`name = '${name}'`)).length) throw new Error("同名のバックアップがあります。");
    const response=await this.request(`/upload${endpoint}?uploadType=resumable`,{method:"POST",
      headers:{"Content-Type":"application/json","X-Upload-Content-Type":"application/gzip","X-Upload-Content-Length":String(file.size)},
      body:JSON.stringify({name,parents:[parent]})});
    const location=response.headers.get("Location");
    if (!location || !location.startsWith("https://www.googleapis.com/upload/drive/v3/files?")) throw transferError();
    await this.request(location,{method:"PUT",headers:{"Content-Type":"application/gzip"},body:file});
  }

  private async target(id:string) {
    if (!(await this.list()).some(item=>item.id===id)) throw new Error("バックアップが見つかりません。");
    return `${endpoint}/${fileId(id)}`;
  }

  async download(id:string,path:string) {
    await saveArchive(await this.request(`${await this.target(id)}?alt=media`),path,this.signal);
  }

  async remove(id:string) {
    await this.request(await this.target(id),{method:"PATCH",headers:{"Content-Type":"application/json"},body:JSON.stringify({trashed:true})});
  }
}
