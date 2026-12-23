import { useEffect, useRef, useState } from "react";
import { ChevronLeft, ChevronRight, Images, X } from "lucide-react";
import type { Client } from "../../contract/api";
import type { ChatTarget, StoredImages } from "../../contract/assistant";
import { translate } from "../language";
import type { useImageDraft } from "./useImageDraft";

type Preview = {start:number; count:number; load:(index:number)=>Promise<string>; close:()=>void};

export function ImagePreview({start,count,load,close}:Preview) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [index,select] = useState(start);
  const [image,show] = useState<{index:number; jpeg?:string}>();
  useEffect(()=>{
    const modal = dialog.current!;
    modal.showModal();
    return ()=>modal.close();
  },[]);
  useEffect(()=>{
    let active = true;
    load(index).then(jpeg=>{if (active) show({index,jpeg});}).catch(()=>{if (active) show({index});});
    return ()=>{active=false;};
  },[index,load]);
  const previous = ()=>select(value=>Math.max(0,value-1));
  const next = ()=>select(value=>Math.min(count-1,value+1));
  return <dialog className="chat-image-preview" ref={dialog} aria-label={translate("添付画像")} onCancel={close}
    onClick={event=>{if (event.target===event.currentTarget) close();}}
    onKeyDown={event=>{
      if (event.key==="ArrowLeft") previous();
      if (event.key==="ArrowRight") next();
    }}>
    <div>
      <header><strong>{translate("添付画像")}</strong><span aria-live="polite">{index+1} / {count}</span>
        {count>1 && <><button type="button" className="quiet" disabled={!index} onClick={previous} aria-label={translate("前の画像")}><ChevronLeft/></button>
          <button type="button" className="quiet" disabled={index===count-1} onClick={next} aria-label={translate("次の画像")}><ChevronRight/></button></>}
        <button type="button" className="quiet" aria-label={translate("閉じる")} onClick={close}><X/></button>
      </header>
      {image?.index!==index ? <p role="status">{translate("読み込み中…")}</p> : image.jpeg ?
        <img src={`data:image/jpeg;base64,${image.jpeg}`} alt={translate("添付画像 {0}",index+1)}/> : <p role="alert">{translate("画像を開けませんでした。")}</p>}
    </div>
  </dialog>;
}

export function SentImages({api,target,thread,images}:{api:Pick<Client,"chatImage">;target:ChatTarget;thread:string;images:StoredImages}) {
  const [open,show] = useState(false);
  return <>
    <button className="sent-images quiet" type="button" aria-haspopup="dialog" onClick={()=>show(true)}><Images/>{translate("添付画像 · {0} 枚",images.count)}</button>
    {open && <ImagePreview start={0} count={images.count} close={()=>show(false)} load={index=>api.chatImage({...target,thread,group:images.group,index})}/>}
  </>;
}

type Props = {draft:ReturnType<typeof useImageDraft>; disabled:boolean; textOnly:boolean; destination?:string};

export function ImageAttachments({draft,disabled,textOnly,destination}:Props) {
  const [preview,open] = useState<number>();
  const {images,error,preparing,remove,dismiss} = draft;
  return <>
    {(!!images.length || preparing || error) && <div className="chat-attachments">
      {!!images.length && <><div>{images.map((jpeg,index)=><span key={index}>
        <button type="button" aria-haspopup="dialog" aria-label={translate("添付画像 {0}",index+1)} onClick={()=>open(index)}><img alt="" src={`data:image/jpeg;base64,${jpeg}`}/></button>
        <button type="button" disabled={disabled || preparing} aria-label={translate("画像 {0} を外す",index+1)} onClick={()=>remove(index)}><X/></button>
      </span>)}</div>
      {textOnly ? <p role="alert">{translate("このコマンドを使うには画像を外してください。")}</p> : destination && <small>{translate("{0} に今回だけ画像を送り、この会話に保存します。",destination)}</small>}</>}
      {preparing && <span role="status">{translate("画像を準備中…")} <button type="button" className="quiet" onClick={draft.cancel}>{translate("キャンセル")}</button></span>}
      {error && <p role="alert">{error} <button type="button" className="quiet" aria-label={translate("閉じる")} onClick={dismiss}><X/></button></p>}
    </div>}
    {preview!==undefined && <ImagePreview start={preview} count={images.length} close={()=>open(undefined)} load={async index=>images[index]}/>}
  </>;
}
