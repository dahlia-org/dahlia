import type { RemoteBackups } from "../src/contract/backups";
import type { StorageAccount, VolumeChange, VolumeKey, VolumeLocation } from "../src/contract/volume";

export function storageFixture(host:string,record:(name:string,value:string)=>void) {
  let volume:VolumeLocation|undefined;
  const files=new Map<string,Uint8Array>();
  return {
    accounts:async():Promise<StorageAccount[]>=>[{host,volume}],
    change:async(input:VolumeChange)=>{
      if (host!==input.host || (volume?.key ?? null)!==input.previous) throw new Error("Unexpected storage change");
      volume=input.namespace ? {key:`volume:${host}:${crypto.randomUUID()}`,namespace:input.namespace,owner:"fixture@example.com",userId:"930"} : undefined;
      if (!volume) record("storage-disconnected",JSON.stringify([...files.keys()]));
    },
    backups:(key:VolumeKey):RemoteBackups=>{
      if (!volume || key!==volume.key) throw new Error("Unexpected storage destination");
      return {
        list:async()=>[...files.keys()].map(id=>({id,name:`${id}.tar.gz`})),
        upload:async(id,path)=>{
          if (files.has(id)) throw new Error("Duplicate upload");
          files.set(id,await Bun.file(path).bytes());
        },
        download:async(id,path)=>{await Bun.write(path,files.get(id)!);},
        remove:async()=>{throw new Error("Unexpected removal");},
      };
    },
  };
}

export async function exerciseStorage(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  connected:boolean,
  expectedMeetings="2",
) {
  const page=".settings-pages section:not([hidden])";
  const location=`${page} .storage-settings`;
  const row=`${page} .backup-row`;
  const dialog=`${page} dialog[open]`;
  const path="/Volumes/demo/notes/user_data_930/backup";
  const click=async(selector:string,text?:string)=>(await find(selector,text)).click();
  async function select(selector:string) {
    const option=await find(`${page} ${selector} option[value^='volume:']`) as HTMLOptionElement;
    const input=option.closest("select")!;
    input.value=option.value;
    input.dispatchEvent(new Event("change",{bubbles:true}));
  }
  async function confirm(message:string,action="キャンセル") {
    const content=await find(`${dialog} p`,message);
    if (content.scrollWidth>content.clientWidth+1 || document.activeElement?.textContent!=="キャンセル") throw new Error("Unsafe storage confirmation");
    await click(`${dialog} button`,action);
    await waitFor(()=>!document.querySelector(dialog));
  }
  await find(`${row} button:enabled`);
  await click(`${page} button:enabled`,"保存場所を管理");
  await find(`${location} code`,"Dahlia Bun/Backups");
  if (!connected) {
    await find(`${location} .storage-row strong`,"accounts.cloud.databricks.com");
    await find(`${location} .storage-row small`,"カタログとスキーマは未設定です。");
    await click(`${location} button:enabled`,"バックアップを開く");
    return;
  }
  await click(`${location} button:enabled`,"保存場所を設定");
  const input=`${location} .volume-editor input`;
  await type(input,"demo./notes");
  await find(`${location} [role=alert]`,"catalog.schema");
  await find(`${location} .primary:disabled`);
  await type(input,"demo.notes");
  await click(`${location} .primary:enabled`,"接続して保存");
  const directory=await find(`${location} code`,path);
  if (directory.scrollWidth>directory.clientWidth+1) throw new Error("Storage path overflows");
  await click(`${location} button:enabled`,"バックアップを開く");
  await click(`${row} .backup-name:enabled`);
  await select(".backup-send");
  const send=`${page} .backup-send > button:enabled`;
  await click(send,"コピーを送信");
  await confirm(path);
  await click(send,"コピーを送信");
  await confirm("fixture@example.com","コピーを送信");
  await find(`${page} [role=status]`,"コピーを送信しました");
  await select(".backup-destination");
  await find(`${page} .backup-path`,path);
  await click('.settings-dialog .session button:enabled');
  await waitFor(()=>!document.querySelector('.settings-dialog[open]'));
  await click('button[aria-label="設定"]');
  await click('.settings-pages nav button','バックアップ');
  await find(`${page} .backup-path`,path);
  await click(`${row} button:enabled`,"復元内容を確認");
  const contents=await find(`${dialog} dl`);
  if (contents.querySelector("dd")?.textContent!==expectedMeetings || contents.closest("dialog")?.textContent?.includes("保管のみ")) throw new Error("Invalid remote generation");
  await click(`${dialog} button`,"キャンセル");
  await click(`${row} .backup-name:enabled`);
  await click(`${page} .backup-options > .actions > button:enabled`,"完全に削除");
  await confirm(path);
  await click(`${page} button:enabled`,"保存場所を管理");
  await click(`${location} button:enabled`,"変更する");
  await click(`${location} .actions > button:enabled`,"保存場所を解除");
  await confirm("保存済みのファイルと AI 接続は残ります","保存場所を解除");
  await find(`${location} [role=status]`,"解除しました");
  await click(`${location} button:enabled`,"バックアップを開く");
  const destination=await find(`${page} .backup-destination select:enabled`) as HTMLSelectElement;
  if (destination.value!=="mac") throw new Error("Storage did not return to Mac");
}
