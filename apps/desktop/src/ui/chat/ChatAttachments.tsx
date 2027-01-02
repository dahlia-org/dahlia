import { createEffect, createSignal, Show, untrack } from "solid-js";
import { ChevronLeft, ChevronRight, X } from "@lucide/solid";
import type { ReferencePreview, ReferenceSource } from "../../contract/assistant";
import { language } from "../language-core";
import { createTranslator } from "../language";

type Preview={start:number;count:number;load:(index:number)=>Promise<string>;close:()=>void};

export function ImagePreview(props:Preview) {
  const t=createTranslator();
  let dialog!:HTMLDialogElement;
  const [index,select]=createSignal(untrack(()=>props.start));
  const [image,show]=createSignal<{index:number;jpeg?:string}>();
  createEffect(()=>true,()=>{
    dialog.showModal();
    return ()=>dialog.close();
  });
  createEffect(index,current=>{
    let active=true;
    void untrack(()=>props.load(current)).then(jpeg=>{if (active) show({index:current,jpeg});},
      ()=>{if (active) show({index:current});});
    return ()=>{active=false;};
  });
  const previous=()=>select(value=>Math.max(0,value-1));
  const next=()=>select(value=>Math.min(props.count-1,value+1));
  return <dialog class="chat-image-preview" ref={dialog} aria-label={t("添付画像")} onCancel={props.close}
    onClick={event=>{if (event.target===dialog) props.close();}}
    onKeyDown={event=>{
      if (event.key==="ArrowLeft") previous();
      if (event.key==="ArrowRight") next();
    }}>
    <div>
      <header><strong>{t("添付画像")}</strong><span aria-live="polite">{index()+1} / {props.count}</span>
        <Show when={props.count>1}>
          <button type="button" class="quiet" disabled={!index()} onClick={previous} aria-label={t("前の画像")}><ChevronLeft/></button>
          <button type="button" class="quiet" disabled={index()===props.count-1} onClick={next} aria-label={t("次の画像")}><ChevronRight/></button>
        </Show>
        <button type="button" class="quiet" aria-label={t("閉じる")} onClick={props.close}><X/></button>
      </header>
      <Show when={image()?.index===index()} fallback={<p role="status">{t("読み込み中…")}</p>}>
        <Show when={image()?.jpeg} fallback={<p role="alert">{t("画像を開けませんでした。")}</p>}>
          <img src={"data:image/jpeg;base64,"+image()?.jpeg} alt={t("添付画像 {0}",index()+1)}/>
        </Show>
      </Show>
    </div>
  </dialog>;
}

export function ReferenceChip(props:{source:ReferenceSource;preview?:ReferencePreview|null;remove:()=>void;disabled?:boolean}) {
  const t=createTranslator();
  const label=()=>t(props.source.kind==="thread" ? "チャット" : props.source.kind==="summary" ? "要約" : "文字起こし");
  return <div>
    <Show when={props.preview} fallback={<small role="status">{label()} · {props.preview===null ?
      t("確認した内容を取得できません。参照を外してください。") : t("読み込み中…")}</small>}>{preview=>
      <details><summary aria-description={preview().title}><bdi>{preview().title}</bdi><span>{label()}</span></summary>
        <small>{new Date(preview().date).toLocaleString(language())}</small>
        <pre class="reference-preview" tabindex={0}>{preview().body}</pre>
      </details>}
    </Show>
    <button class="quiet" type="button" disabled={props.disabled} aria-label={props.preview ?
      t("「{0}」の参照を外す",props.preview.title) : t("参照を外す")} onClick={props.remove}><X/></button>
  </div>;
}
