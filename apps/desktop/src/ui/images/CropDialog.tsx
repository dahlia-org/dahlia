import {useLayoutEffect,useRef,useState} from "react";
import {Crop as CropIcon,Maximize,Undo2} from "lucide-react";
import type {Crop} from "../../contract/media";
import {translate} from "../language";
import {cropRegion,pixelFrame,sameFrame,validFrame,type PixelFrame,type Size} from "./crop-geometry";
import {CropSelection} from "./CropSelection";

type Props={original:string; initial:Crop|null; busy:boolean; stale:boolean; error:string; cancel:()=>void; save:(region:Crop|null)=>void};
const edges={left:"左",top:"上",right:"右",bottom:"下"} as const;
type Edge=keyof PixelFrame;

export function CropDialog({original,initial,busy,stale,error,cancel,save}:Props) {
  const dialog=useRef<HTMLDialogElement>(null);
  const [size,setSize]=useState<Size>();
  const [failed,setFailed]=useState(false);
  const [edited,setEdited]=useState<PixelFrame>();
  const [draft,setDraft]=useState<{edge:Edge; value:string}>();
  const saved=size && pixelFrame(initial,size);
  const frame=edited ?? saved;
  const valid=!!size && !!frame && validFrame(frame,size) && draft?.value!=="";
  const changed=!!saved && !!frame && (!sameFrame(frame,saved) || !!initial && !cropRegion(frame,size!));
  const entire=!!size && !!frame && !cropRegion(frame,size);
  useLayoutEffect(()=>{
    const modal=dialog.current!;
    modal.showModal();
    return ()=>modal.close();
  },[]);
  const warning=stale ? translate("画像が変更されました。開き直してください。") : failed ? translate("画像を開けませんでした。") :
    error || (size && !valid ? translate("幅と高さがそれぞれ 2 px 以上になるように指定してください。") : "");
  const extent=(edge:Edge)=>edge==="left" || edge==="right" ? size!.width : size!.height;
  return <dialog ref={dialog} className="crop-dialog" data-unsaved aria-label={translate("画像を切り抜く")}
    onCancel={event=>{event.preventDefault(); if (!busy) cancel();}}>
    <div className="crop-heading">
      <CropIcon/><h2>{translate("画像を切り抜く")}</h2>
      {valid && <output>{frame.right-frame.left} × {frame.bottom-frame.top} px</output>}
      <div className="crop-controls">
        <button type="button" disabled={!changed || busy || stale} onClick={()=>setEdited(undefined)}>
          <Undo2/>{translate("変更をリセット")}</button>
        <button type="button" disabled={!size || busy || stale || entire} onClick={()=>setEdited(pixelFrame(null,size!))}>
          <Maximize/>{translate("画像全体を使う")}</button>
      </div>
    </div>
    <p className="crop-hint">{translate("ドラッグで範囲を選び、枠の内側で移動します。四隅と枠は矢印キーで 1 px、Shift と併用で 10 px 調整できます。")}</p>
    <div className="crop-stage">
      <div className="crop-area" inert={busy || stale}>
        <img draggable={false} src={original} alt={translate("元画像")} onError={()=>setFailed(true)}
          onLoad={({currentTarget})=>setSize({width:currentTarget.naturalWidth,height:currentTarget.naturalHeight})}/>
        {size && frame && <CropSelection frame={frame} size={size} entire={entire} valid={valid} change={setEdited}/>}
      </div>
    </div>
      <details><summary>{translate("数値で調整")}</summary>
        {size && frame && <div className="crop-fields">{(Object.keys(edges) as Edge[]).map(edge=><label key={edge}>
          {translate(edges[edge])}<input type="number" min={0} max={100} step="any" disabled={busy || stale}
            value={draft?.edge===edge ? draft.value : Number((frame[edge]/extent(edge)*100).toFixed(3))}
            onBlur={()=>setDraft(undefined)} onChange={({currentTarget})=>{
              setDraft({edge,value:currentTarget.value});
              if (currentTarget.value) setEdited({...frame,[edge]:Math.round(currentTarget.valueAsNumber*extent(edge)/100)});
            }}/>%</label>)}</div>}
      </details>
    {warning && <p role="alert">{warning}</p>}
    <div className="crop-footer">
      <span role="status">{busy ? translate("文字を認識中…") : translate("元画像は残ります。保存すると、この Mac で文字を再認識します。")}</span>
      <button type="button" disabled={busy} onClick={cancel}>{translate("キャンセル")}</button>
      <button type="button" disabled={!valid || !changed || busy || stale} onClick={()=>save(cropRegion(frame!,size!))}>{translate("保存")}</button>
    </div>
  </dialog>;
}
