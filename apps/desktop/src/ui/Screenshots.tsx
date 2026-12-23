import { requestError,translate } from "./language";
import { useEffect, useRef, useState, type MouseEvent } from "react";
import {Camera,Check} from "lucide-react";
import {GalleryToolbar,thumbnailWidth} from "./images/GalleryToolbar";
import {selectItem,type Selection} from "./list-selection";
import {date} from "./time";
import type { Client } from "../contract/api";
import type { Shot } from "../contract/media";
import { imagePlan, type GenerationPlan } from "../contract/generation-models";
import {ImageEditor,type Gallery,type Viewer} from "./images/ImageEditor";
import { useShotPreview } from "./images/useShotPreview";
import {ConfirmButton} from "./ConfirmButton";

type Shared = {api:Client; id:string};
type Picker={selected:boolean; busy:boolean; toggle:(event:MouseEvent)=>void};
function Picture({api,id,shot,visit,gallery,picker}: Shared & {shot:Shot; visit?:number; gallery:Gallery; picker?:Picker}) {
  const [expanded,setExpanded] = useState(false);
  const ref = useRef<HTMLButtonElement>(null);
  const current = useShotPreview(api, id, shot, ref, !!gallery.viewer);
  const src=current?.src;
  const [error,setError] = useState("");
  const [saving,setSaving] = useState(false);
  const [editedCaption,setCaption] = useState<string>();
  const [editedExclusion,setExcluded] = useState<boolean>();
  const caption=editedCaption ?? shot.caption ?? "";
  const excluded=editedExclusion ?? !!shot.hidden;
  const [describing,setDescribing] = useState(false);
  const recognition = useRef<symbol | null>(null);
  const [proposal,setProposal] = useState("");
  const changed=caption!==(shot.caption ?? "") || excluded!==!!shot.hidden;
  useEffect(()=>{
    if (!changed) { setCaption(undefined); setExcluded(undefined); }
  },[changed,editedCaption,editedExclusion]);
  const pending=changed || !!proposal || describing || saving;
  const [plan,setPlan] = useState<GenerationPlan>();
  const model = plan?.primary;
  const fallback = plan?.fallback;
  useEffect(()=>{
    if (!expanded) return;
    let active = true;
    setPlan(undefined);
    void api.settings({}).then(({preferences})=>{if (active) setPlan(imagePlan(preferences));}).catch(reason=>{if (active) setError(String(reason));});
    return ()=>{ active=false; };
  },[api,expanded]);
  useEffect(()=>{
    setProposal(""); setDescribing(false);
    return ()=>{
      if (!recognition.current) return;
      recognition.current=null;
      void api.stopDescription({id,shot:shot.id}).catch(()=>{});
    };
  },[api,id,shot.id,shot.version,shot.hidden,excluded]);
  useEffect(() => {
    if (!visit || shot.hidden) return;
    setExpanded(true);
    ref.current?.focus({preventScroll:true});
    ref.current?.scrollIntoView({block:"center"});
  }, [visit, shot.hidden]);
  return <article className="picture" data-expanded={expanded && !picker}>
  <div inert={!!picker}>
  <ImageEditor api={api} id={id} shot={shot} button={ref} src={src} failure={current?.failure}
    expanded={expanded && !picker} toggle={()=>setExpanded(!expanded)} gallery={gallery}/>
  {picker ? caption && <span className="shot-caption">{caption}</span> : !expanded && !pending ? <button type="button" className="shot-caption" onClick={()=>setExpanded(true)}>
    {caption || translate("説明を追加")}</button> :
  <form className="details shot-description" data-unsaved={pending || undefined} onSubmit={event => {
    event.preventDefault();
    if (!changed || saving) return;
    setSaving(true); setError("");
    void api.annotate({id,shot:shot.id,caption,hidden:excluded})
      .catch(reason => setError(requestError(reason))).finally(()=>setSaving(false));
  }}>
    <label>{translate("画像の説明")}<textarea name="caption" placeholder={translate("説明を追加")} value={caption} onChange={event=>setCaption(event.target.value)}/></label>
    <label><input type="checkbox" name="hidden" checked={excluded} onChange={event=>setExcluded(event.target.checked)}/>{translate("要約・書き出しから除外")}</label>
    {expanded && !excluded && !shot.hidden && !shot.processing?.automatic && (describing ? <button type="button" onClick={()=>void api.stopDescription({id,shot:shot.id}).catch(reason=>setError(String(reason)))}>{translate("画像認識を中止")}</button> : model?.model ?
      <ConfirmButton label={translate("AI で説明を作成")} disabled={!src} message={fallback ?
        translate("この画像（保存済みの切り抜きがあればその範囲）を {0} / {1} に送信しますか？ 失敗した場合は {2} / {3} にも一度だけ送ります。",model.provider,model.model,fallback.provider,fallback.model) :
        translate("この画像（保存済みの切り抜きがあればその範囲）だけを {0} / {1} に送信しますか？", model.provider, model.model)} accept={()=>{
        setDescribing(true); setError(""); setProposal("");
        const token=recognition.current=Symbol();
        void api.describeImage({id,shot:shot.id,version:shot.version,...model,fallback})
          .then(text=>{ if (recognition.current===token) setProposal(text); })
          .catch(reason=>{ if (recognition.current===token) setError(String(reason)); })
          .finally(()=>{ if (recognition.current===token) { recognition.current=null; setDescribing(false); } });
      }}/> : <small>{translate("設定で画像認識モデルを選択できます。")}</small>)}
    {proposal && <><p>{proposal}</p><button type="button" onClick={()=>{setCaption(proposal);setProposal("");}}>{translate("説明欄に反映")}</button>
      <button type="button" onClick={()=>setProposal("")}>{translate("提案を破棄")}</button></>}
    {changed && <div className="actions"><button disabled={saving}>{translate("保存")}</button>
      <button type="button" disabled={saving} onClick={()=>{setCaption(undefined);setExcluded(undefined);setError("");}}>{translate("キャンセル")}</button></div>}
    {error && <p role="alert">{error}</p>}
  </form>}</div>
  {picker && <button type="button" className="shot-pick" aria-pressed={picker.selected} disabled={picker.busy}
    aria-label={`${translate("スクリーンショット")} · ${date(shot.created)} ${caption}`} onClick={picker.toggle}>
    <span>{picker.selected && <Check/>}</span>
  </button>}
  </article>;
}

export function Screenshots({api,id,shots,shortcut,jump,locked}: Shared & {shots:Shot[]; shortcut:boolean; locked:boolean; jump?:{shot?:string;visit:number}}) {
  const [viewer,select]=useState<Viewer>();
  const [selection,pick]=useState<Selection>();
  const [busy,setBusy]=useState(false);
  const grid=useRef<HTMLDivElement>(null);
  const selected=selection && new Set(selection.ids);
  const [initialWidth]=useState(thumbnailWidth);
  useEffect(()=>{pick(undefined);},[jump?.visit]);
  if (!shots.length) return <div className="empty"><Camera/><b>{translate("スクリーンショット")}</b>
    {translate("右上のカメラから範囲を選んで撮影できます。")}{shortcut && <kbd>{translate("⇧⌘S で撮影")}</kbd>}</div>;
  return <div className="gallery" onClickCapture={event=>{
    if (event.target instanceof Element) event.target.closest<HTMLButtonElement>(".gallery-controls > button, .shot-pick")?.focus({preventScroll:true});
  }} onKeyDown={event=>{
    if (!selection || busy || event.target instanceof Element && event.target.closest("dialog")) return;
    if (event.key==="Escape") pick(undefined);
    else if (event.metaKey && event.key.toLowerCase()==="a") pick({ids:shots.map(shot=>shot.id)});
    else return;
    event.preventDefault(); event.stopPropagation();
  }}>
  <GalleryToolbar api={api} id={id} shots={shots} grid={grid} locked={locked} selection={selected} select={pick} busy={busy} setBusy={setBusy}/>
  <div className="shots" ref={grid} style={{"--shot-width":`${initialWidth}px`} as React.CSSProperties}>
  {shots.map((shot,index) => <Picture key={shot.id} api={api} id={id} shot={shot}
    picker={selected && {selected:selected.has(shot.id),busy,toggle:event=>pick(selectItem(shots.map(item=>item.id),selection,undefined,shot.id,event))}}
    gallery={{viewer:viewer?.shot===shot.id ? viewer : undefined,select,previous:shots[index-1]?.id,next:shots[index+1]?.id}}
    visit={jump?.shot === shot.id ? jump.visit : undefined}/>)}</div></div>;
}
