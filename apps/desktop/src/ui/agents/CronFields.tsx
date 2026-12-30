import { Clock } from "lucide-react";
import { useEffect, useState } from "react";
import type { Client } from "../../contract/api";
import { language, translate } from "../language";

export function useCronPreview(api:Client,cron?:string) {
  const [result,set]=useState<{cron:string;next:number|null}>();
  useEffect(()=>{
    if (!cron) return;
    let current=true;
    const timer=setTimeout(()=>{
      void api.previewCron({cron}).then(next=>{if (current) set({cron,next});},()=>{if (current) set({cron,next:null});});
    },180);
    return ()=>{current=false;clearTimeout(timer);};
  },[api,cron]);
  return !cron ? null : result?.cron===cron ? result.next : undefined;
}

export function CronFields({expression,change,preview}:{expression:string;change:(value:string)=>void;preview?:number|null}) {
  const parts=expression.trim().split(/ +/);
  const labels=language()==="ja" ? ["分","時間","日","月","曜日"] : ["Min","Hour","Day","Month","Weekday"];
  return <>
    <label>{translate("cron 式")}<input spellCheck={false} maxLength={256} required value={expression}
      aria-invalid={preview===null} onChange={event=>change(event.target.value)}/></label>
    <dl className="cron-fields">{labels.map((label,i)=><div key={label}>
      <dt>{label}</dt><dd>{parts[i] || "–"}</dd>
    </div>)}</dl>
    {preview===null ? <small role="alert">{translate("cron 式を確認してください。")}</small>
      : <small role="status" className="cron-preview"><Clock aria-hidden/>{preview===undefined ? translate("読み込み中…")
        : translate("次回 {0}",new Date(preview).toLocaleString(language(),{month:"short",day:"numeric",weekday:"short",hour:"2-digit",minute:"2-digit"}))}</small>}
  </>;
}
