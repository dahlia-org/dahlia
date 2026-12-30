import {useLayoutEffect,useRef,useState,type ReactNode} from "react";
import {Copy,Crop,Download,Link2,Info,Minus,Plus,X} from "lucide-react";
import type {Shot} from "../../contract/media";
import {translate} from "../language";
import {date} from "../time";
import "./viewer.css";

type Props={
  src?:string; shot:Shot; busy:boolean; error:string; status:string; children:ReactNode;
  info:boolean; toggleInfo:()=>void; move:(direction:"previous"|"next")=>void;
  crop:()=>void; copyLink?:()=>void; exportImage:(copy:boolean)=>void; close:()=>void;
};

function imageBytes(src:string) {
  const length=src.length-src.indexOf(",")-1;
  return length*3/4-(src.endsWith("==") ? 2 : src.endsWith("=") ? 1 : 0);
}

export function ImageViewer({src,shot,busy,error,status,children,crop,copyLink,exportImage,close,info,toggleInfo,move}:Props) {
  const dialog=useRef<HTMLDialogElement>(null);
  const stage=useRef<HTMLDivElement>(null);
  const [zoom,setZoom]=useState(100);
  const [size,setSize]=useState<{width:number;height:number}>();
  useLayoutEffect(()=>{
    const panel=dialog.current!;
    panel.showModal();
    return ()=>panel.close();
  },[]);
  useLayoutEffect(()=>{
    const area=stage.current!;
    area.scrollTo((area.scrollWidth-area.clientWidth)/2,(area.scrollHeight-area.clientHeight)/2);
  },[zoom,info,size]);
  const actions=[
    {label:translate("切り抜く"),icon:Crop,run:crop,disabled:busy || !src},
    {label:translate("画像情報"),icon:Info,run:toggleInfo,pressed:info},
    {label:translate("画像をコピー"),icon:Copy,run:()=>exportImage(true),disabled:busy || !src},
    ...copyLink ? [{label:translate("要約用の Markdown をコピー"),icon:Link2,run:copyLink,disabled:busy || !src}] : [],
    {label:translate("画像を保存"),icon:Download,run:()=>exportImage(false),disabled:busy || !src},
    {label:translate("閉じる"),icon:X,run:close},
  ];
  return <dialog ref={dialog} className="shot-viewer" aria-label={translate("スクリーンショット")}
    onKeyDown={event=>{
      if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey || event.nativeEvent.isComposing) return;
      if (event.key!=="ArrowLeft" && event.key!=="ArrowRight") return;
      event.preventDefault(); event.stopPropagation();
      if (!busy) move(event.key==="ArrowLeft" ? "previous" : "next");
    }}
    onCancel={event=>{event.preventDefault();close();}}
    onClick={event=>{if (event.target===dialog.current || event.target===stage.current) close();}}>
    <div className="viewer-actions" role="group" aria-label={translate("画像の操作")}>
      {actions.map(({label,icon:Icon,run,disabled,pressed})=><button key={label} type="button" aria-label={label}
        aria-pressed={pressed} disabled={disabled} onClick={run}><Icon/></button>)}
    </div>
    <div className="viewer-stage" ref={stage} tabIndex={0} aria-label={translate("スクリーンショット")}>
      {src ? <img src={src} draggable={false} alt={translate("スクリーンショット")} onLoad={({currentTarget})=>setSize({width:currentTarget.naturalWidth,height:currentTarget.naturalHeight})}
        style={{width:size ? `min(${zoom}cqw,${zoom*size.width/size.height}cqh)` : "100%"}}/> :
        !error && <span role="status">{translate("読み込み中…")}</span>}
    </div>
    {info && src && <section className="viewer-info" aria-label={translate("画像情報")}>
      <h3>{translate("画像情報")}</h3>
      <dl>
        <dt>{translate("撮影日時")}</dt><dd>{date(shot.created)}</dd>
        <dt>{translate("ファイル形式")}</dt><dd>{src.slice(5,src.indexOf(";"))}</dd>
        <dt>{translate("ファイルサイズ")}</dt><dd>{Math.ceil(imageBytes(src)/1000)} kB</dd>
        {size && <><dt>{translate("画像サイズ")}</dt><dd>{size.width} × {size.height} px</dd></>}
      </dl>
      {shot.caption && <><h3>{translate("画像の説明")}</h3><p>{shot.caption}</p></>}
      {children}
    </section>}
    <div className="viewer-zoom">
      <button type="button" aria-label={translate("縮小")} disabled={zoom<=100} onClick={()=>setZoom(zoom-25)}><Minus/></button>
      <button type="button" aria-description={translate("全体を表示")} onClick={()=>setZoom(100)}>{zoom}%</button>
      <button type="button" aria-label={translate("拡大")} disabled={zoom>=400} onClick={()=>setZoom(zoom+25)}><Plus/></button>
    </div>
    {(error || busy || status) && <p className="viewer-notice" role={error ? "alert" : "status"}>{error || (busy ? translate("処理中…") : status)}</p>}
  </dialog>;
}
