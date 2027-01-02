import { createEffect, createMemo, createSignal, Show, untrack } from "solid-js";
import { Crop, Maximize, Undo2 } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { Shot } from "../../contract/media";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { adjustFrame, cropRegion, drawFrame, pixelFrame, sameFrame, validFrame, type Handle, type PixelFrame, type Point, type Size } from "./crop-geometry";

const edges={left:"左",top:"上",right:"右",bottom:"下"} as const;
type Edge=keyof PixelFrame;
const handles={"top-left":"左上の角","top-right":"右上の角","bottom-left":"左下の角","bottom-right":"右下の角",move:"選択範囲を移動"} as const;
type Drag={pointer:number;handle:Handle|"draw";start:Point;frame:PixelFrame};
type Pointer=PointerEvent & {currentTarget:HTMLDivElement};

export function CropDialog(props:{api:Pick<Client,"image"|"editImage">;id:string;shot:Shot;readOnly:boolean;close:()=>void}) {
  const t=createTranslator();
  const {api,id,shot}=untrack(()=>({api:props.api,id:props.id,shot:props.shot}));
  const target={id,shot:shot.id,version:shot.version};
  const [original,show]=createSignal<string>();
  const [size,measure]=createSignal<Size>();
  const [edited,change]=createSignal<PixelFrame>();
  const [draft,type]=createSignal<{edge:Edge;value:string}>();
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  const stale=()=>props.readOnly || props.shot.version!==target.version;
  const saved=createMemo(()=>size() && pixelFrame(shot.crop,size()!));
  const frame=()=>edited() ?? saved()!;
  const valid=()=>!!size() && validFrame(frame(),size()!) && draft()?.value!=="";
  const entire=()=>!!size() && !cropRegion(frame(),size()!);
  const changed=()=>!!saved() && (!sameFrame(saved()!,frame()) || !!shot.crop && entire());
  const warning=()=>stale() ? t("画像が変更されました。開き直してください。") :
    error() || (size() && !valid() ? t("幅と高さがそれぞれ 2 px 以上になるように指定してください。") : "");
  let dialog!:HTMLDialogElement,saving=false,drag:Drag|undefined;
  createEffect(()=>true,()=>{
    dialog.showModal();
    let active=true;
    void api.image({...target,original:true}).then(src=>{if (active) show(src);},reason=>{if (active) fail(requestError(reason));});
    return ()=>{active=false;dialog.close();};
  });
  async function save() {
    if (saving || stale() || !changed() || !valid()) return;
    saving=true;lock(true);fail("");
    try {
      await api.editImage({...target,crop:cropRegion(frame(),size()!)});
      props.close();
    } catch (reason) {fail(requestError(reason));}
    finally {saving=false;lock(false);}
  }
  function point(event:Pointer) {
    const bounds=event.currentTarget.getBoundingClientRect();
    return {x:Math.round((event.clientX-bounds.left)*size()!.width/bounds.width),
      y:Math.round((event.clientY-bounds.top)*size()!.height/bounds.height)};
  }
  function begin(event:Pointer) {
    if (!event.isPrimary || event.button!==0) return;
    const button=(event.target as HTMLElement).closest<HTMLButtonElement>("[data-handle]");
    const handle=button?.dataset.handle as Handle|undefined;
    const draw=!handle || handle==="move" && (entire() || event.shiftKey);
    drag={pointer:event.pointerId,handle:draw ? "draw" : handle,start:point(event),frame:frame()};
    event.currentTarget.setPointerCapture(event.pointerId);
    button?.focus({preventScroll:true});
  }
  function move(event:Pointer) {
    if (!drag || drag.pointer!==event.pointerId) return;
    const {start,handle,frame:initial}=drag;
    const end=point(event),delta={x:end.x-start.x,y:end.y-start.y};
    if (handle==="draw") change(Math.abs(delta.x)<2 || Math.abs(delta.y)<2 ? initial : drawFrame(start,end,size()!));
    else change(adjustFrame(initial,handle,delta,size()!));
  }
  function nudge(event:KeyboardEvent,handle:Handle) {
    if (event.altKey || event.ctrlKey || event.metaKey || event.isComposing) return;
    const step=event.shiftKey ? 10 : 1;
    const x=event.key==="ArrowLeft" ? -step : event.key==="ArrowRight" ? step : 0;
    const y=event.key==="ArrowUp" ? -step : event.key==="ArrowDown" ? step : 0;
    if (!x && !y) return;
    event.preventDefault();
    change(adjustFrame(frame(),handle,{x,y},size()!));
  }
  const extent=(edge:Edge)=>edge==="left" || edge==="right" ? size()!.width : size()!.height;
  const inset=()=>{
    const {top,right,bottom,left}=frame(),{width,height}=size()!;
    return [top/height,1-right/width,1-bottom/height,left/width].map(value=>value*100+"%").join(" ");
  };
  return <dialog ref={dialog} class="crop-dialog" data-unsaved aria-label={t("画像を切り抜く")}
    onCancel={event=>{event.preventDefault();if (!saving) props.close();}}>
    <div class="crop-heading">
      <Crop/><h2>{t("画像を切り抜く")}</h2>
      <Show when={valid()}><output>{frame().right-frame().left} × {frame().bottom-frame().top} px</output></Show>
      <div class="crop-controls">
        <button disabled={!changed() || busy() || stale()} onClick={()=>change(undefined)}><Undo2/>{t("変更をリセット")}</button>
        <button disabled={!size() || busy() || stale() || entire()} onClick={()=>change(pixelFrame(null,size()!))}><Maximize/>{t("画像全体を使う")}</button>
      </div>
    </div>
    <p class="crop-hint">{t("ドラッグで範囲を選び、枠の内側で移動します。四隅と枠は矢印キーで 1 px、Shift と併用で 10 px 調整できます。")}</p>
    <div class="crop-stage">
      <div class="crop-area" inert={busy() || stale()}>
        <Show when={original()} fallback={!warning() && <span role="status">{t("読み込み中…")}</span>}>{src=>
          <img draggable="false" src={src()} alt={t("元画像")} onError={()=>fail(t("画像を開けませんでした。"))}
            onLoad={({currentTarget})=>measure({width:currentTarget.naturalWidth,height:currentTarget.naturalHeight})}/>}
        </Show>
        <Show when={size()}>
          <div class="crop-selection" onPointerDown={begin} onPointerMove={move} onLostPointerCapture={()=>{drag=undefined;}}
            onPointerCancel={()=>{if (drag) change(drag.frame);drag=undefined;}}>
            <Show when={valid()}><div class="crop-bounds" style={{inset:inset()}} data-entire={entire() ? "true" : "false"}>
              {(Object.keys(handles) as Handle[]).map(handle=><button data-handle={handle} aria-label={t(handles[handle])}
                aria-keyshortcuts="ArrowLeft ArrowRight ArrowUp ArrowDown" onKeyDown={event=>nudge(event,handle)}/>)}
            </div></Show>
          </div>
        </Show>
      </div>
    </div>
    <details><summary>{t("数値で調整")}</summary>
      <Show when={size()}><div class="crop-fields">{(Object.keys(edges) as Edge[]).map(edge=><label>
        {t(edges[edge])}<input type="number" min="0" max="100" step="any" disabled={busy() || stale()}
          value={draft()?.edge===edge ? draft()!.value : Number((frame()[edge]/extent(edge)*100).toFixed(3))}
          onBlur={()=>type(undefined)} onInput={({currentTarget})=>{
            type({edge,value:currentTarget.value});
            if (currentTarget.value) change({...frame(),[edge]:Math.round(currentTarget.valueAsNumber*extent(edge)/100)});
          }}/>%</label>)}</div></Show>
    </details>
    <Show when={warning()}><p role="alert">{warning()}</p></Show>
    <div class="crop-footer">
      <span role="status">{busy() ? t("文字を認識中…") : t("元画像は残ります。保存すると、この Mac で文字を再認識します。")}</span>
      <button disabled={busy()} onClick={props.close}>{t("キャンセル")}</button>
      <button disabled={!valid() || !changed() || busy() || stale()} onClick={save}>{t("保存")}</button>
    </div>
  </dialog>;
}
