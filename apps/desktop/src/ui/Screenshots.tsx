import { requestError,translate } from "./language";
import { useEffect, useRef, useState, type MouseEvent } from "react";
import {Camera,Check} from "lucide-react";
import {GalleryToolbar,thumbnailWidth} from "./images/GalleryToolbar";
import {selectItem,type Selection} from "./list-selection";
import {date} from "./time";
import type { Client } from "../contract/api";
import type { Shot } from "../contract/media";
import {ImageEditor,type Gallery,type Viewer} from "./images/ImageEditor";
import { useShotPreview } from "./images/useShotPreview";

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
  const changed=caption!==(shot.caption ?? "") || excluded!==!!shot.hidden;
  useEffect(()=>{
    if (!changed) { setCaption(undefined); setExcluded(undefined); }
  },[changed,editedCaption,editedExclusion]);
  const pending=changed || saving;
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
