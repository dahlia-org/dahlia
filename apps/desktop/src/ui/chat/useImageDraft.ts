import { useRef, useState, type ClipboardEvent, type DragEvent } from "react";
import type { DraftController } from "./useChatDraft";
import { chatImageLimits } from "../../contract/assistant";
import { translate } from "../language";

function readFile(file:File) {
  return new Promise<string>((resolve,reject)=>{
    const reader = new FileReader();
    reader.onload = ()=>resolve(String(reader.result).split(",")[1]);
    reader.onerror = ()=>reject(reader.error);
    reader.readAsDataURL(file);
  });
}

export function useImageDraft({value,change}:DraftController, disabled:boolean) {
  const {images}=value;
  const [error,fail] = useState("");
  const [reading,setReading] = useState(false);
  const preparing=reading || !!value.preparing;
  const [dragging,drag] = useState(false);
  const batch = useRef<string|null>(null);
  async function add(files:FileList) {
    if (disabled || preparing || batch.current || !files.length) return;
    const incoming = Array.from(files);
    if (incoming.length+images.length>chatImageLimits.count) return fail(translate("一度に添付できる画像は10枚までです。"));
    if (incoming.some(file=>!file.size || file.size>chatImageLimits.inputBytes || !/^image\/(png|jpeg|gif|webp|tiff)$/.test(file.type))) {
      return fail(translate("25 MiB 以下の PNG・JPEG・GIF・TIFF・WebP を選択してください。"));
    }
    const id=crypto.randomUUID();
    batch.current=id;
    fail("");
    setReading(true);
    try {
      if (!await change({action:"prepare",batch:id,count:incoming.length})) return;
      for (const file of incoming) {
        if (batch.current!==id) return;
        const data = await readFile(file);
        if (batch.current!==id) return;
        if (!await change({action:"append",data,batch:id})) {cancel();return;}
      }
    } catch {
      if (batch.current===id) {cancel();fail(translate("画像を読み込めませんでした。ファイルを確認してください。"));}
    } finally {
      if (batch.current===id) {batch.current=null;setReading(false);}
    }
  }
  const events = {
    onPaste(event:ClipboardEvent) {
      if (!event.clipboardData.files.length) return;
      event.preventDefault();
      void add(event.clipboardData.files);
    },
    onDragOver(event:DragEvent) {
      if (!event.dataTransfer.types.includes("Files")) return;
      event.preventDefault();
      event.dataTransfer.dropEffect = disabled || preparing ? "none" : "copy";
      drag(!disabled && !preparing);
    },
    onDragLeave(event:DragEvent) {
      if (!event.currentTarget.contains(event.relatedTarget as Node|null)) drag(false);
    },
    onDrop(event:DragEvent) {
      if (!event.dataTransfer.files.length) return;
      event.preventDefault();
      drag(false);
      void add(event.dataTransfer.files);
    },
  };
  function cancel() {
    const id=batch.current ?? value.preparing;
    batch.current=null;
    setReading(false);
    if (id) void change({action:"cancel",batch:id});
  }
  function dismiss() {fail("");if (value.error) void change({action:"dismiss"});}
  const remove=(index:number)=>change({action:"remove",index});
  const problem=value.error==="size" ? translate("下書きの画像が合計25 MiBを超えます。不要な添付を外してください。") :
    value.error==="read" ? translate("画像を読み込めませんでした。ファイルを確認してください。") : "";
  return {images,error:error || problem,preparing,dragging,events,add,remove,dismiss,cancel};
}
