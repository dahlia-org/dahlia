import {useEffect,useRef,useState,type RefObject} from "react";
import {Crop,EyeOff,ScanText} from "lucide-react";
import type {Client} from "../../contract/api";
import {summaryImageLink} from "../../contract/summary-image-link";
import type {Shot,ShotRevision} from "../../contract/media";
import {requestError,translate} from "../language";
import {date,elapsed} from "../time";
import {CropDialog} from "./CropDialog";
import {ImageActions} from "./ImageActions";
import {ImageStatus} from "./ImageStatus";
import {ImageViewer} from "./ImageViewer";

export type Viewer={shot:string; info:boolean};
export type Gallery={viewer?:Viewer; select:(viewer?:Viewer)=>void; previous?:string; next?:string};
type Props={api:Client; id:string; shot:Shot; button:RefObject<HTMLButtonElement|null>; gallery:Gallery;
  src?:string; failure?:string; expanded:boolean; toggle:()=>void};
type Editing={original:string; initial:Shot["crop"]; version:number};

function Recognition({api,target,inline=false}:{api:Client;target:ShotRevision;inline?:boolean}) {
  const {id,shot,version}=target;
  const [text,setText]=useState<string>();
  const [error,setError]=useState("");
  useEffect(()=>{
    let active=true;
    api.imageText({id,shot,version}).then(value=>{if (active) setText(value);})
      .catch(reason=>{if (active) setError(requestError(reason));});
    return ()=>{active=false;};
  },[api,id,shot,version]);
  if (error) return <p role="alert">{error}</p>;
  return <div className="shot-ocr">
    <h3><ScanText/>{translate("認識した文字")}</h3>
    {text ? (inline ? <textarea readOnly aria-label={translate("認識した文字")} value={text}/> : <p>{text}</p>) :
      <span>{text===undefined ? translate("読み込み中…") : version ? translate("文字は見つかりませんでした。") : translate("未認識")}</span>}
  </div>;
}

export function ImageEditor({api,id,shot,button,src,failure,expanded,toggle,gallery}:Props) {
  const [editing,edit]=useState<Editing>();
  const {viewer,select,previous,next}=gallery;
  const viewing=!!viewer;
  const pendingCrop=useRef<symbol | null>(null);
  const restoreFocus=useRef(false);
  useEffect(()=>{
    if (editing) restoreFocus.current=!viewing;
    else if (restoreFocus.current && !viewing) {
      restoreFocus.current=false;
      button.current?.focus({preventScroll:true});
      button.current?.scrollIntoView({block:"nearest"});
    }
  },[editing,button,viewing]);
  const [busy,setBusy]=useState(false);
  const [error,setError]=useState("");
  const [status,report]=useState("");
  const target={id,shot:shot.id,version:shot.version};

  async function run(action:()=>Promise<void>) {
    if (busy) return;
    setBusy(true); setError(""); report("");
    try {await action();} catch (reason) {setError(requestError(reason));}
    finally {setBusy(false);}
  }
  const crop=()=>run(async()=>{
    const request=pendingCrop.current=Symbol();
    const original=await api.image({...target,original:true});
    if (request!==pendingCrop.current) return;
    edit({original,initial:shot.crop,version:shot.version});
  });
  const save=(region:Shot["crop"])=>run(async()=>{
    await api.editImage({...target,version:editing?.version ?? shot.version,crop:region});
    report(editing ? translate("切り抜きと認識結果を更新しました。") : translate("文字を再認識しました。"));
    edit(undefined);
  });
  const copyLink=shot.hidden ? undefined : ()=>run(async()=>{
    await api.copySummary({markdown:`![${translate("スクリーンショット")}](${summaryImageLink(shot.id)})`});
    report(translate("コピーしました"));
  });
  const exportImage=(copy:boolean)=>run(async()=>{
    if (await api.exportImage({...target,copy})) report(copy ? translate("コピーしました") : translate("画像を保存しました。"));
  });
  return <div className="shot-editor" data-unsaved={busy || !!editing || undefined}>
    <ImageActions disabled={busy || !src} crop={crop} recognize={()=>save(shot.crop)} exportImage={exportImage} copyLink={copyLink}>
      <button type="button" ref={button} className="shot" aria-haspopup="dialog" aria-expanded={viewing} aria-disabled={!src} onClick={()=>{
        if (!src) return;
        report(""); setError(""); select({shot:shot.id,info:false});
      }}
        aria-label={`${translate("スクリーンショット")} · ${date(shot.created)}`}>
        {src ? <img src={src} draggable={false} alt={translate("スクリーンショット")}/> : <span>{failure || translate("読み込み中…")}</span>}
      </button>
    </ImageActions>
    <div className="shot-meta">
      <time dateTime={new Date(shot.created).toISOString()}>{date(shot.created)}</time>
      {shot.offsetMs!==null && <span>· {elapsed(shot.offsetMs)}</span>}
      {shot.crop && <span><Crop/>{translate("切り抜き済み")}</span>}
      {shot.hidden && <span><EyeOff/>{translate("除外中")}</span>}
      {expanded && <button type="button" className="shot-collapse" onClick={toggle}>{translate("説明を閉じる")}</button>}
    </div>
    {!editing && (busy || status) && <p role="status">{busy ? translate("処理中…") : status}</p>}
    {!editing && error && <p role="alert">{error}</p>}
    <ImageStatus api={api} id={id} shot={shot} expanded={expanded}/>
    {expanded && <Recognition inline key={`${shot.version}:${!!shot.analysis}`} api={api} target={target}/>}
    {viewer && !editing && <ImageViewer key={shot.version} src={src} shot={shot} busy={busy} error={failure || error} status={status} crop={crop} exportImage={exportImage} copyLink={copyLink}
      info={viewer.info} toggleInfo={()=>select({...viewer,info:!viewer.info})}
      move={direction=>{
        const destination=direction==="previous" ? previous : next;
        if (destination) { report(""); setError(""); select({...viewer,shot:destination}); }
      }}
      close={()=>{pendingCrop.current=null;restoreFocus.current=true;select();}}>
      <Recognition key={`${shot.version}:${!!shot.analysis}`} api={api} target={target}/>
    </ImageViewer>}
    {editing && <CropDialog {...editing} stale={editing.version!==shot.version} busy={busy} error={error}
      cancel={()=>{edit(undefined); setError("");}} save={save}/>}
  </div>;
}
