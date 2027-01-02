import type { DraftChange } from "../../contract/chat-draft";
import { chatImageLimits } from "../../contract/assistant";
import { translate } from "../language-core";

function readFile(file:File) {
  return new Promise<string>((resolve,reject)=>{
    const reader = new FileReader();
    reader.onload = ()=>resolve(String(reader.result).split(",")[1]);
    reader.onerror = ()=>reject(reader.error);
    reader.readAsDataURL(file);
  });
}

export function imageProblem(incoming:File[],count:number) {
  if (incoming.length+count>chatImageLimits.count) return translate("一度に添付できる画像は10枚までです。");
  if (incoming.some(file=>!file.size || file.size>chatImageLimits.inputBytes || !/^image\/(png|jpeg|gif|webp|tiff)$/.test(file.type))) {
    return translate("25 MiB 以下の PNG・JPEG・GIF・TIFF・WebP を選択してください。");
  }
}

export async function uploadImages(incoming:File[],id:string,current:()=>boolean,change:(change:DraftChange)=>Promise<boolean>,cancel:()=>void) {
  if (!await change({action:"prepare",batch:id,count:incoming.length})) return;
  for (const file of incoming) {
    if (!current()) return;
    const data = await readFile(file);
    if (!current()) return;
    if (!await change({action:"append",data,batch:id})) {cancel();return;}
  }
}
