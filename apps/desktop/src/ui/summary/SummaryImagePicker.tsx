import { useEffect, useRef, useState } from "react";
import { ChevronLeft, ChevronRight, ImageOff, Images, Sparkles } from "lucide-react";
import type { Client } from "../../contract/api";
import type { GenerationPlan } from "../../contract/generation-models";
import type { ModelChoice } from "../../contract/provider";
import type { SummaryImageReview, SummaryImageSelection } from "../../contract/summary-images";
import { translate } from "../language";
import { clock, date, elapsed } from "../time";
import { useSummaryPreviews } from "./useSummaryPreviews";

type Props={
  api:Pick<Client,"previewSummaryImage">; id:string; review:SummaryImageReview; model?:ModelChoice;
  stale:boolean; busy:boolean; cancel:()=>void; confirm:(selection:SummaryImageSelection)=>void;
};

function Destination({label,plan}:{label:string;plan:GenerationPlan}) {
  const {primary,fallback}=plan;
  return <div><dt>{label}</dt><dd>{primary.provider} / {primary.model}
    {fallback && <span>{translate("失敗時のみ：{0} / {1}",fallback.provider,fallback.model)}</span>}
  </dd></div>;
}

export function SummaryImagePicker({api,id,review,model,stale,busy,cancel,confirm}:Props) {
  const dialog=useRef<HTMLDialogElement>(null);
  const strip=useRef<HTMLDivElement>(null);
  const [index,setIndex]=useState(0);
  const [excluded,setExcluded]=useState<string[]>([]);
  const {candidates,revision,eligible,captions}=review;
  const previews=useSummaryPreviews(api,id,review,model);
  const current=candidates[index];
  const source=previews[current.id];
  const included=candidates.filter(shot=>previews[shot.id] && !excluded.includes(shot.id)).map(shot=>shot.id);
  const pending=candidates.some(shot=>previews[shot.id]===undefined && !excluded.includes(shot.id));
  const failed=candidates.some(shot=>previews[shot.id]===null);
  const cleared=excluded.length===candidates.length;
  useEffect(()=>{
    const modal=dialog.current!;
    modal.showModal();
    return ()=>modal.close();
  },[]);
  useEffect(()=>{
    strip.current?.children[index]?.scrollIntoView({block:"nearest",inline:"nearest"});
  },[index]);
  const previous=()=>setIndex(value=>Math.max(0,value-1));
  const next=()=>setIndex(value=>Math.min(candidates.length-1,value+1));
  const title=translate("要約に使う画像");
  return <dialog className="summary-review" ref={dialog} aria-label={title} onCancel={cancel}
    onKeyDown={event=>{
      if (event.altKey || event.metaKey || event.ctrlKey || event.key!=="ArrowLeft" && event.key!=="ArrowRight") return;
      event.preventDefault();
      if (event.key==="ArrowLeft") previous(); else next();
    }}>
    <div className="review-heading">
      <Images/><h2>{title}</h2>
      <span aria-live="polite">{translate("{0} 枚中 {1} 枚を選択",candidates.length,included.length)}</span>
      <button type="button" onClick={()=>setExcluded(cleared ? [] : candidates.map(shot=>shot.id))}>
        {cleared ? translate("すべて選択") : translate("選択を解除")}
      </button>
    </div>
    <div className="review-content">
      <div className="review-stage">
        {source ? <img src={source} alt={translate("画像 {0} のプレビュー",index+1)}/> :
          <p role="status">{source===null ? translate("画像を開けませんでした。") : translate("読み込み中…")}</p>}
      </div>
      <div className="review-focus">
        <time dateTime={new Date(current.created).toISOString()}>{date(current.created)}{current.offsetMs!==null && ` · ${elapsed(current.offsetMs)}`}</time>
        <button type="button" disabled={!index} onClick={previous} aria-label={translate("前の画像")}><ChevronLeft/></button>
        <span aria-live="polite">{index+1} / {candidates.length}</span>
        <button type="button" disabled={index===candidates.length-1} onClick={next} aria-label={translate("次の画像")}><ChevronRight/></button>
      </div>
      <div className="review-strip" ref={strip}>
        {candidates.map((shot,position)=>{
          const thumbnail=previews[shot.id];
          return <div key={shot.id} data-active={index===position}>
            <button type="button" aria-current={index===position} aria-label={translate("画像 {0} を表示",position+1)} onClick={()=>setIndex(position)}>
              {thumbnail ? <img alt="" src={thumbnail}/> : thumbnail===null ? <ImageOff/> : <span>…</span>}
              <time>{shot.offsetMs===null ? clock(shot.created) : elapsed(shot.offsetMs)}</time>
            </button>
            <input type="checkbox" disabled={!thumbnail} checked={included.includes(shot.id)} aria-label={translate("画像 {0} を送信",position+1)}
              onChange={event=>{
                setIndex(position);
                setExcluded(event.target.checked ? excluded.filter(key=>key!==shot.id) : [...excluded,shot.id]);
              }}/>
          </div>;
        })}
      </div>
      <div className="review-notes">
        {eligible>candidates.length && <p>{translate("説明のない {0} 枚から時系列で候補を選んでいます。",eligible)}</p>}
        <p>{translate("選択は今回だけです。画像認識には選んだ画像だけを送り、要約には会議の本文と画像の説明を送ります。")}</p>
        {captions>0 && <p>{translate("保存済みの説明 {0} 件は、画像を外しても本文に含まれます。",captions)}</p>}
        {failed && <p role="status">{translate("表示できなかった画像は送信しません。")}</p>}
      </div>
      <dl className="review-destinations">
        {(included.length>0 || pending) && <Destination label={translate("画像認識")} plan={review.vision}/>}
        <Destination label={translate("要約モデル")} plan={review.summary}/>
      </dl>
    </div>
    <div className="review-buttons">
      {stale && <span role="alert">{translate("新しい版があります。")}</span>}
      <button type="button" onClick={cancel}>{translate("キャンセル")}</button>
      <button type="button" disabled={pending || stale || busy} onClick={()=>confirm({revision,included})}>
        <Sparkles/>{pending ? translate("画像を準備中…") : included.length ? translate("{0} 枚で要約を生成",included.length) : translate("画像なしで生成")}
      </button>
    </div>
  </dialog>;
}
