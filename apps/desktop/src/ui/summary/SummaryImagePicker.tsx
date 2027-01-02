import { createEffect, createMemo, createSignal, For, Show, untrack } from "solid-js";
import { ChevronLeft, ChevronRight, ImageOff, Images, Sparkles } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { GenerationPlan } from "../../contract/generation-models";
import type { ModelChoice } from "../../contract/provider";
import type { SummaryImageReview, SummaryImageSelection } from "../../contract/summary-images";
import { createTranslator } from "../language";
import { clock, date, elapsed } from "../time";

type Props={api:Pick<Client,"previewSummaryImage">;id:string;review:SummaryImageReview;model?:ModelChoice;
  stale:string;disabled:boolean;cancel:()=>void;confirm:(selection:SummaryImageSelection)=>void};

function Destination(props:{label:string;plan:GenerationPlan}) {
  const t=createTranslator();
  return <div><dt>{props.label}</dt><dd>{props.plan.primary.provider} / {props.plan.primary.model}
    <Show when={props.plan.fallback}>{item=><span>{t("失敗時のみ：{0} / {1}",item().provider,item().model)}</span>}</Show>
  </dd></div>;
}

export function SummaryImagePicker(props:Props) {
  const t=createTranslator();
  const {api,id,review,model}=untrack(()=>({api:props.api,id:props.id,review:props.review,model:props.model}));
  const {candidates,revision,eligible,captions}=review;
  const [index,select]=createSignal(0);
  const [excluded,exclude]=createSignal<string[]>([]);
  const [previews,show]=createSignal<Record<string,string|null>>({});
  const current=()=>candidates[index()];
  const included=createMemo(()=>candidates.filter(shot=>previews()[shot.id] && !excluded().includes(shot.id)).map(shot=>shot.id));
  const pending=()=>candidates.some(shot=>previews()[shot.id]===undefined && !excluded().includes(shot.id));
  const cleared=()=>excluded().length===candidates.length;
  let dialog!:HTMLDialogElement,strip!:HTMLDivElement;
  createEffect(()=>true,()=>{
    dialog.showModal();
    let active=true;
    const queue=candidates.values();
    async function load() {
      for (const {id:shot} of queue) {
        if (!active) return;
        let src:string|null=null;
        try {
          const jpeg=await api.previewSummaryImage({id,shot,revision,model});
          if (!active) return;
          const image=document.createElement("img");
          image.src="data:image/jpeg;base64,"+jpeg;
          await image.decode();
          src=image.src;
        } catch {src=null;}
        if (active) show(previous=>({...previous,[shot]:src}));
      }
    }
    void load();void load();
    return ()=>{active=false;dialog.close();};
  });
  createEffect(index,i=>strip.children[i]?.scrollIntoView({block:"nearest",inline:"nearest"}));
  const previous=()=>select(i=>Math.max(0,i-1));
  const next=()=>select(i=>Math.min(candidates.length-1,i+1));
  return <dialog class="summary-review" ref={dialog} aria-label={t("要約に使う画像")} onCancel={event=>{event.preventDefault();props.cancel();}}
    onKeyDown={event=>{
      if (event.altKey || event.metaKey || event.ctrlKey || event.key!=="ArrowLeft" && event.key!=="ArrowRight") return;
      event.preventDefault();
      if (event.key==="ArrowLeft") previous();else next();
    }}>
    <div class="review-heading">
      <Images/><h2>{t("要約に使う画像")}</h2>
      <span aria-live="polite">{t("{0} 枚中 {1} 枚を選択",candidates.length,included().length)}</span>
      <button onClick={()=>exclude(cleared() ? [] : candidates.map(shot=>shot.id))}>{t(cleared() ? "すべて選択" : "選択を解除")}</button>
    </div>
    <div class="review-content">
      <div class="review-stage">
        <Show when={previews()[current().id]} fallback={<p role="status">{t(previews()[current().id]===null ? "画像を開けませんでした。" : "読み込み中…")}</p>}>
          {src=><img src={src()} alt={t("画像 {0} のプレビュー",index()+1)}/>}
        </Show>
      </div>
      <div class="review-focus">
        <time>{date(current().created)}{current().offsetMs!==null && " · "+elapsed(current().offsetMs!)}</time>
        <button disabled={!index()} onClick={previous} aria-label={t("前の画像")}><ChevronLeft/></button>
        <span aria-live="polite">{index()+1} / {candidates.length}</span>
        <button disabled={index()===candidates.length-1} onClick={next} aria-label={t("次の画像")}><ChevronRight/></button>
      </div>
      <div class="review-strip" ref={strip}>
        <For each={candidates}>{(shot,position)=><div data-active={index()===position() ? "true" : "false"}>
          <button aria-current={index()===position() ? "true" : "false"} aria-label={t("画像 {0} を表示",position()+1)} onClick={()=>select(position())}>
            <Show when={previews()[shot.id]} fallback={previews()[shot.id]===null ? <ImageOff/> : <span>…</span>}>
              {src=><img alt="" src={src()}/>}
            </Show>
            <time>{shot.offsetMs===null ? clock(shot.created) : elapsed(shot.offsetMs)}</time>
          </button>
          <input type="checkbox" disabled={!previews()[shot.id]} checked={included().includes(shot.id)}
            aria-label={t("画像 {0} を送信",position()+1)} onChange={event=>{
              select(position());
              exclude(event.currentTarget.checked ? excluded().filter(key=>key!==shot.id) : [...excluded(),shot.id]);
            }}/>
        </div>}</For>
      </div>
      <div class="review-notes">
        {eligible>candidates.length && <p>{t("説明のない {0} 枚から時系列で候補を選んでいます。",eligible)}</p>}
        <p>{t("選択は今回だけです。画像認識には選んだ画像だけを送り、要約には会議の本文と画像の説明を送ります。")}</p>
        {captions>0 && <p>{t("保存済みの説明 {0} 件は、画像を外しても本文に含まれます。",captions)}</p>}
        <Show when={candidates.some(shot=>previews()[shot.id]===null)}><p role="status">{t("表示できなかった画像は送信しません。")}</p></Show>
      </div>
      <dl class="review-destinations">
        <Show when={included().length>0 || pending()}><Destination label={t("画像認識")} plan={review.vision}/></Show>
        <Destination label={t("要約モデル")} plan={review.summary}/>
      </dl>
    </div>
    <div class="review-buttons">
      <Show when={props.stale}><span role="alert">{props.stale}</span></Show>
      <button onClick={props.cancel}>{t("キャンセル")}</button>
      <button disabled={pending() || !!props.stale || props.disabled} onClick={()=>props.confirm({revision,included:included()})}>
        <Sparkles/>{pending() ? t("画像を準備中…") : included().length ? t("{0} 枚で要約を生成",included().length) : t("画像なしで生成")}
      </button>
    </div>
  </dialog>;
}
