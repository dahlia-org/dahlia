import { createEffect, createMemo, createSignal, For, Show, untrack } from "solid-js";
import { Camera, Check, Copy, Crop, Download, Ellipsis, EyeOff, Grid2X2, Grid3X3, Info, Link2, ListChecks, Minus, Plus, ScanText, X } from "@lucide/solid";
import type { JSX } from "@solidjs/web";
import { popoverKeys } from "../../../lib/components/ui/popover-behavior";
import type { Client } from "../../contract/api";
import type { Shot, ShotRevision } from "../../contract/media";
import { summaryImageLink } from "../../contract/summary-image-link";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { date,elapsed } from "../time";
import { stageLabel } from "./image-stage";
import { thumbnailWidth,widthKey } from "./thumbnail-width";
import { Confirm } from "../ConfirmButton";
import { selectItem, type Selection } from "../list-selection";
import { createShotPreview } from "./shot-preview";
import { CropDialog } from "./CropDialog";
import "./viewer.css";

type API=Pick<Client,"deleteShots"|"image"|"imageText"|"annotate"|"editImage"|"copySummary"|"exportImage"|"controlImageJob"|"removeImageAnalysis">;
type Props={api:API;id:string;shots:Shot[];locked:boolean;selected?:string;readOnly:boolean;shortcut:boolean};

export function Screenshots(props:Props) {
  const t=createTranslator();
  const [viewer,view]=createSignal<string>();
  const [width,resize]=createSignal(thumbnailWidth());
  const [selection,pick]=createSignal<Selection>();
  const [busy,lock]=createSignal(false);
  const [error,report]=createSignal("");
  const selected=createMemo(()=>new Set(selection()?.ids));
  const targets=createMemo(()=>!selected().size ? [] : props.shots.filter(shot=>selected().has(shot.id)).map(({id,version})=>({id,version})));
  const ids=()=>props.shots.map(shot=>shot.id);
  const all=()=>targets().length===props.shots.length;
  let grid!:HTMLDivElement,toggle!:HTMLButtonElement,deleting=false;
  const selectionScope=createMemo(()=>props.readOnly || props.locked || !props.shots.length ? false : props.selected);
  createEffect(selectionScope,()=>{pick(undefined);report("");});
  function finish() {
    pick(undefined);report("");toggle.focus({preventScroll:true});
  }
  async function remove() {
    if (deleting || props.readOnly || props.locked || !targets().length) return;
    deleting=true;lock(true);report("");
    try {await props.api.deleteShots({id:props.id,shots:targets()});finish();}
    catch (reason) {report(requestError(reason));}
    finally {deleting=false;lock(false);}
  }
  return <Show when={props.shots.length>0} fallback={<div class="empty"><Camera/><b>{t("スクリーンショット")}</b>
    {t("右上のカメラから範囲を選んで撮影できます。")}{props.shortcut && <kbd>{t("⇧⌘S で撮影")}</kbd>}</div>}>
    <div class="gallery" onKeyDown={event=>{
      if (!selection() || deleting || (event.target as Element).closest("dialog")) return;
      if (event.key==="Escape") finish();
      else if (event.metaKey && event.key.toLowerCase()==="a") pick({ids:ids()});
      else return;
      event.preventDefault();event.stopPropagation();
    }}>
      <div class="gallery-toolbar" data-unsaved={busy() || undefined}>
        <label><Grid3X3/><input type="range" min="110" max="200" value={width()} aria-label={t("サムネイルの大きさ")}
          onInput={event=>{
            resize(event.currentTarget.valueAsNumber);
            try {localStorage.setItem(widthKey,event.currentTarget.value);} catch {}
          }}/><Grid2X2/></label>
        <Show when={!props.readOnly}><div class="gallery-controls">
          <Show when={selection()}>
            <span role="status">{t("{0} 枚中 {1} 枚を選択",props.shots.length,targets().length)}</span>
            <button disabled={busy()} onClick={event=>{event.currentTarget.focus();pick({ids:all() ? [] : ids()});}}>{t(all() ? "すべて解除" : "すべて選択")}</button>
            <span class="gallery-delete"><Show when={JSON.stringify(targets())} keyed>{_versions=>
              <Confirm label={t("削除")} disabled={busy() || props.locked || !targets().length} run={remove}
                message={t("選択した {0} 枚を削除しますか？元画像と認識結果は復元できません。要約とその履歴には説明文だけが残ります。",targets().length)}/>}
            </Show></span>
          </Show>
          <button ref={toggle} disabled={busy() || props.locked} aria-pressed={selection() ? "true" : "false"} onClick={()=>{
            if (selection()) return finish();
            if (grid.querySelector("[data-unsaved]")) return report(t("画像の編集を保存またはキャンセルしてから選択してください。"));
            report("");pick({ids:[]});toggle.focus({preventScroll:true});
          }}><Show when={!selection()}><ListChecks/></Show>{t(selection() ? "完了" : "選択")}</button>
        </div></Show>
        <Show when={error()}><p role="alert">{error()}</p></Show>
      </div>
      <div ref={grid} class="shots" style={{"--shot-width":width()+"px"}}>
        <For each={props.shots} keyed={shot=>shot.id}>{(shot,index)=>
          <Picture api={props.api} id={props.id} shot={shot()} readOnly={props.readOnly} selected={shot().id===props.selected}
            selecting={!!selection()} picked={selected().has(shot().id)} deleting={busy()} pick={event=>{
              event.currentTarget.focus({preventScroll:true});pick(selectItem(ids(),selection(),undefined,shot().id,event));
            }}
            viewing={viewer()===shot().id} view={view} move={delta=>{
              const next=props.shots[index()+delta];
              if (next) view(next.id);
            }}/>}
        </For>
      </div>
    </div>
  </Show>;
}

type PictureProps={api:API;id:string;shot:Shot;readOnly:boolean;selected:boolean;viewing:boolean;
  selecting:boolean;picked:boolean;deleting:boolean;pick:(event:MouseEvent & {currentTarget:HTMLButtonElement})=>void;
  view:(id?:string)=>void;move:(delta:number)=>void};

function Picture(props:PictureProps) {
  const t=createTranslator();
  const {api,id}=untrack(()=>({api:props.api,id:props.id}));
  const [cropping,crop]=createSignal(false);
  const [editing,edit]=createSignal(false);
  const [error,report]=createSignal("");
  const [busy,lock]=createSignal(false);
  const [status,notify]=createSignal("");
  const [menu,showMenu]=createSignal<{left:number;top:number;version:number}>();
  let button!:HTMLButtonElement,trigger!:HTMLButtonElement,working=false;
  const target=():ShotRevision=>({id,shot:props.shot.id,version:props.shot.version});
  createEffect(()=>props.selected,selected=>{
    if (selected) {button.focus({preventScroll:true});button.scrollIntoView({block:"center"});}
  });
  const version=createMemo(()=>props.shot.version);
  const key=untrack(()=>props.shot.id);
  const {image,display,failure,fail,reload}=createShotPreview(api,id,key,version,()=>button,()=>props.viewing || props.selected);
  const unavailable=()=>busy() || !image() || props.readOnly || props.selecting;
  function openMenu(event:MouseEvent | KeyboardEvent) {
    event.preventDefault();
    if (unavailable()) return;
    const pointer="clientX" in event && event.type==="contextmenu" && (event.clientX || event.clientY);
    const anchor=trigger.getBoundingClientRect();
    showMenu({left:pointer ? event.clientX : anchor.left,top:pointer ? event.clientY : anchor.bottom+4,version:version()});
  }
  function closeMenu() {
    showMenu(undefined);trigger.focus({preventScroll:true});
  }
  async function act(task:()=>Promise<void|string>) {
    if (working || props.readOnly) return;
    working=true;lock(true);report("");notify("");
    try {notify(await task() || "");} catch (reason) {report(requestError(reason));}
    finally {working=false;lock(false);}
  }
  return <article class="picture" data-expanded="false" data-unsaved={busy() || undefined}>
    <div inert={props.selecting}>
    <div class="shot-preview" onContextMenu={openMenu} onKeyDown={event=>{
      if (!event.isComposing && !event.repeat && (event.key==="ContextMenu" || event.shiftKey && event.key==="F10")) openMenu(event);
    }}>
      <button ref={button} class="shot" aria-haspopup="dialog" aria-expanded={props.viewing ? "true" : "false"}
        aria-disabled={image() ? "false" : "true"} aria-label={t("スクリーンショット")+" · "+date(props.shot.created)}
        onClick={()=>{if (image()) props.view(key);}}>
        <Show when={image()} fallback={<span>{failure() || t("読み込み中…")}</span>}>{url=>
          <img src={url()} alt={t("スクリーンショット")} draggable="false" onError={()=>{display(undefined);fail(t("画像を表示できません。"));}}/>}
        </Show>
      </button>
      <Show when={!props.readOnly}><div class="shot-tools">
        <button aria-label={t("切り抜く")} disabled={busy() || !image()} onClick={()=>crop(true)}><Crop/></button>
        <button ref={trigger} aria-label={t("画像の操作")} aria-haspopup="menu" aria-expanded={menu() ? "true" : "false"} disabled={unavailable()} onClick={openMenu}><Ellipsis/></button>
      </div></Show>
      <Show when={menu()} keyed>{point=>{
        let panel!:HTMLDivElement;
        createEffect(()=>unavailable() || point.version!==version(),invalid=>{if (invalid) showMenu(undefined);});
        createEffect(()=>true,()=>{
          panel.showPopover();
          panel.style.left=Math.max(6,Math.min(point.left,window.innerWidth-panel.offsetWidth-6))+"px";
          panel.style.top=Math.max(6,Math.min(point.top,window.innerHeight-panel.offsetHeight-6))+"px";
          panel.querySelector("button")?.focus({preventScroll:true});
        });
        return <div ref={panel} class="shot-menu" role="menu" popover="auto" aria-label={t("画像の操作")}
          onToggle={event=>{if (event.newState==="closed" && menu()===point) showMenu(undefined);}}
          onKeyDown={event=>popoverKeys(event,panel,closeMenu)}>
          <ImageActions api={api} target={target} shot={props.shot} readOnly={props.readOnly} disabled={unavailable()}
            crop={()=>crop(true)} run={act} closeMenu={closeMenu}/>
        </div>;
      }}</Show>
    </div>
    <Show when={failure()}><button onClick={()=>reload(n=>n+1)}>{t("再試行")}</button></Show>
    <div class="shot-meta">
      <time>{date(props.shot.created)}</time>
      <Show when={props.shot.offsetMs!==null}><span>· {elapsed(props.shot.offsetMs!)}</span></Show>
      <Show when={props.shot.crop}><span><Crop/>{t("切り抜き済み")}</span></Show>
      <Show when={props.shot.hidden}><span><EyeOff/>{t("除外中")}</span></Show>
    </div>
    <button class="shot-caption" disabled={props.readOnly || busy()} onClick={()=>edit(true)}>{props.shot.caption || t("説明を追加")}</button>
    <Show when={props.shot.processing}>{job=>{
      const retryable=()=>["waiting","interrupted","failed"].includes(job().status);
      const change=(action:"stop"|"retry")=>act(()=>api.controlImageJob({...target(),action,token:job().token}));
      return <div class="image-status" data-attention={retryable() || undefined}>
        <span role="status">{stageLabel(job(),t)}
          {job().automatic && job().stage==="device" && !retryable() && <small>{t("この後 AI に送信")}</small>}</span>
        <Show when={!props.readOnly}>
          <Show when={retryable()}>
            <Show when={job().automatic ? job().token : undefined} keyed
              fallback={<button disabled={busy()} onClick={()=>change("retry")}>{t("再試行")}</button>}>
              {token=><Confirm disabled={busy()} label={t("再試行")} run={()=>act(()=>api.controlImageJob({...target(),token,action:"retry"}))}
                message={t("画像を再送して解析しますか？ 設定した画像認識モデルと代替モデルのみを使用します。")}/>}
            </Show>
          </Show>
          <button disabled={busy()} aria-label={t("この画像の処理を中止")} onClick={()=>change("stop")}><X/></button>
        </Show>
      </div>;
    }}</Show>
    <Show when={!props.shot.processing && props.shot.analysis}>{analysis=><div class="image-status" data-complete>
      <span>{t(analysis().caption ? "AI の説明と文字" : "AI の認識結果")}<small>{analysis().provider} / {analysis().model}</small></span>
      <Show when={!props.readOnly && String(version())} keyed>{_version=>
        <Confirm disabled={busy()} label={t("AI の結果を削除")} run={()=>act(()=>api.removeImageAnalysis(target()))}
          message={t("AI が追加した説明と文字を削除します。手動で編集した説明と Mac で認識した文字は残ります。")}/>}
      </Show>
    </div>}</Show>
    <Show when={error()}><p role="alert">{error()}</p></Show>
    <Show when={status()}><p role="status">{status()}</p></Show>
    <Show when={editing()}><Description api={api} id={id} shot={props.shot} readOnly={props.readOnly} close={()=>edit(false)}/></Show>
    <Show when={props.viewing}>
      <Viewer {...props} crop={()=>crop(true)} src={image()} failure={failure()} target={target} close={()=>{
        props.view();button.focus({preventScroll:true});button.scrollIntoView({block:"nearest"});
      }}/>
    </Show>
    <Show when={cropping()}><CropDialog api={api} id={id} shot={props.shot} readOnly={props.readOnly}
      close={()=>{crop(false);if (!props.viewing) button.focus({preventScroll:true});}}/></Show>
    </div>
    <Show when={props.selecting}><button class="shot-pick" aria-pressed={props.picked ? "true" : "false"} disabled={props.deleting}
      aria-label={t("スクリーンショット")+" · "+date(props.shot.created)+" "+(props.shot.caption ?? "")} onClick={props.pick}>
      <span><Show when={props.picked}><Check/></Show></span>
    </button></Show>
  </article>;
}

function Description(props:{api:API;id:string;shot:Shot;readOnly:boolean;close:()=>void}) {
  const t=createTranslator();
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  let dialog!:HTMLDialogElement,field!:HTMLTextAreaElement,hidden!:HTMLInputElement,saving=false;
  const shot=untrack(()=>props.shot);
  createEffect(()=>true,()=>{
    field.value=shot.caption ?? "";hidden.checked=!!shot.hidden;
    dialog.showModal();field.focus();
    return ()=>dialog.close();
  });
  async function save() {
    if (saving || props.readOnly) return;
    if (field.value===(shot.caption ?? "") && hidden.checked===!!shot.hidden) return dialog.close();
    if (props.shot.caption!==shot.caption || props.shot.hidden!==shot.hidden) {
      fail(t("画像が変更されました。開き直してください。"));return;
    }
    saving=true;lock(true);fail("");
    try {
      await props.api.annotate({id:props.id,shot:shot.id,caption:field.value,hidden:hidden.checked});
      dialog.close();
    } catch (reason) {fail(requestError(reason));}
    finally {saving=false;lock(false);}
  }
  return <dialog ref={dialog} class="settings" aria-label={t("画像の説明")} onClose={props.close} onCancel={e=>{if (saving) e.preventDefault();}}>
    <form class="details shot-description" data-unsaved onSubmit={e=>{e.preventDefault();void save();}}>
      <label>{t("画像の説明")}<textarea ref={field} name="caption" readonly={busy()}/></label>
      <label><input ref={hidden} type="checkbox" disabled={busy()}/>{t("要約・書き出しから除外")}</label>
      <Show when={error()}><p role="alert">{error()}</p></Show>
      <div class="actions"><button type="button" disabled={busy()} onClick={()=>dialog.close()}>{t("キャンセル")}</button>
        <button disabled={busy() || props.readOnly}>{t("保存")}</button></div>
    </form>
  </dialog>;
}

function ImageActions(props:Pick<PictureProps,"api"|"shot"|"readOnly"> & {
  target:()=>ShotRevision;crop:()=>void;disabled:boolean;run:(task:()=>Promise<string>)=>void;closeMenu?:()=>void;recognized?:()=>void;
}) {
  const t=createTranslator();
  function Action(action:{label:string;disabled?:boolean;click:()=>void;children:JSX.Element}) {
    return <button role={props.closeMenu ? "menuitem" : undefined} aria-label={action.label} disabled={props.disabled || action.disabled}
      onClick={()=>{props.closeMenu?.();action.click();}}>{action.children}{props.closeMenu && action.label}</button>;
  }
  function save(copy:boolean) {
    props.run(async()=>await props.api.exportImage({...props.target(),copy}) ? t(copy ? "コピーしました" : "画像を保存しました。") : "");
  }
  return <>
    <Show when={!props.readOnly}>
      <Action label={t("切り抜く")} click={props.crop}><Crop/></Action>
      <Action label={t("文字を再認識")} disabled={!!props.shot.processing} click={()=>props.run(async()=>{
        await props.api.editImage({...props.target(),crop:props.shot.crop});
        props.recognized?.();return t("文字を再認識しました。");
      })}><ScanText/></Action>
    </Show>
    <Action label={t("画像をコピー")} click={()=>save(true)}><Copy/></Action>
    <Show when={!props.shot.hidden}>
      <Action label={t("要約用の Markdown をコピー")} click={()=>props.run(async()=>{
        await props.api.copySummary({markdown:"!["+t("スクリーンショット")+"]("+summaryImageLink(props.shot.id)+")"});
        return t("コピーしました");
      })}><Link2/></Action>
    </Show>
    <Action label={t("画像を保存")} click={()=>save(false)}><Download/></Action>
  </>;
}

function Viewer(props:PictureProps & {crop:()=>void;src?:string;failure:string;target:()=>ShotRevision;close:()=>void}) {
  const t=createTranslator();
  const [zoom,scale]=createSignal(100);
  const [info,toggle]=createSignal(false);
  const [ratio,measure]=createSignal<number>();
  const [text,show]=createSignal<string>();
  const [textError,report]=createSignal("");
  const [status,notify]=createSignal("");
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  const api=untrack(()=>props.api);
  let dialog!:HTMLDialogElement,stage!:HTMLDivElement,working=false;
  createEffect(()=>true,()=>{dialog.showModal();return ()=>dialog.close();});
  createEffect(()=>[zoom(),ratio(),info()],()=>stage.scrollTo((stage.scrollWidth-stage.clientWidth)/2,(stage.scrollHeight-stage.clientHeight)/2));
  const revision=createMemo(()=>info() ? props.shot.version+":"+!!props.shot.analysis+":"+props.shot.recognized : "");
  createEffect(revision,value=>{
    show(undefined);report("");
    if (!value) return;
    let active=true;
    void api.imageText(untrack(props.target)).then(body=>{if (active) show(body);},reason=>{if (active) report(requestError(reason));});
    return ()=>{active=false;};
  });
  async function run(request:()=>Promise<string>) {
    if (working || !props.src) return;
    working=true;lock(true);fail("");notify("");
    try {notify(await request());} catch (reason) {fail(requestError(reason));}
    finally {working=false;lock(false);}
  }
  return <dialog ref={dialog} class="shot-viewer" aria-label={t("スクリーンショット")} onCancel={event=>{
    event.preventDefault();if (!working) props.close();
  }} onKeyDown={event=>{
    if (event.metaKey || event.ctrlKey || event.altKey || event.shiftKey || event.isComposing || working) return;
    if (event.key==="ArrowLeft" || event.key==="ArrowRight") {event.preventDefault();props.move(event.key==="ArrowLeft" ? -1 : 1);}
  }}>
    <div class="viewer-actions" role="group" aria-label={t("画像の操作")}>
      <button aria-label={t("画像情報")} aria-pressed={info() ? "true" : "false"} onClick={()=>toggle(!info())}><Info/></button>
      <ImageActions api={api} target={props.target} shot={props.shot} readOnly={props.readOnly} disabled={busy() || !props.src}
        crop={props.crop} run={run} recognized={()=>toggle(true)}/>
      <button aria-label={t("閉じる")} disabled={busy()} onClick={props.close}><X/></button>
    </div>
    <div ref={stage} class="viewer-stage" tabindex={0} aria-label={t("スクリーンショット")} onClick={e=>{if (!working && e.target===stage) props.close();}}>
      <Show when={props.src} fallback={<span role="status">{props.failure || t("読み込み中…")}</span>}>{src=>
        <img src={src()} draggable="false" alt={t("スクリーンショット")} onLoad={e=>measure(e.currentTarget.naturalWidth/e.currentTarget.naturalHeight)}
          style={{width:ratio() ? "min("+zoom()+"cqw,"+zoom()*ratio()!+"cqh)" : "100%"}}/>}
      </Show>
    </div>
    <Show when={info()}><section class="viewer-info" aria-label={t("画像情報")}>
      <h3>{t("画像情報")}</h3><p>{date(props.shot.created)}</p>
      <Show when={props.shot.caption}><h3>{t("画像の説明")}</h3><p>{props.shot.caption}</p></Show>
      <div class="shot-ocr"><h3>{t("認識した文字")}</h3>
        <Show when={!textError()} fallback={<p role="alert">{textError()}</p>}>
          <p>{text() || t(text()===undefined ? "読み込み中…" : props.shot.version ? "文字は見つかりませんでした。" : "未認識")}</p>
        </Show>
      </div>
    </section></Show>
    <div class="viewer-zoom">
      <button aria-label={t("縮小")} disabled={zoom()<=100} onClick={()=>scale(n=>n-25)}><Minus/></button>
      <button aria-description={t("全体を表示")} onClick={()=>scale(100)}>{zoom()}%</button>
      <button aria-label={t("拡大")} disabled={zoom()>=400} onClick={()=>scale(n=>n+25)}><Plus/></button>
    </div>
    <Show when={error() || busy() || status()}><p class="viewer-notice" role={error() ? "alert" : "status"}>
      {error() || (busy() ? t("処理中…") : status())}</p></Show>
  </dialog>;
}
