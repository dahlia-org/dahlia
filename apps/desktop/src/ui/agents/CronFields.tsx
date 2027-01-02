import { createSignal, createEffect } from "solid-js";
import { Clock } from "@lucide/solid";
import type { AutomationAPI } from "./automation-api";
import { language, translate } from "../language-core";

export function createCronPreview(api:AutomationAPI,read:()=>string|undefined) {
  const [result,set]=createSignal<{cron:string;next:number|null}>();
  createEffect(read,cron=>{
    if (!cron) return;
    let current=true;
    const timer=setTimeout(()=>{
      void api.previewCron({cron}).then(next=>{if (current) set({cron,next});},()=>{if (current) set({cron,next:null});});
    },180);
    return ()=>{current=false;clearTimeout(timer);};
  });
  return ()=>!read() ? null : result()?.cron===read() ? result()?.next : undefined;
}

export function CronFields(props:{expression:string;change:(value:string)=>void;preview?:number|null}) {
  const parts=()=>props.expression.trim().split(/ +/);
  const labels=language()==="ja" ? ["分","時間","日","月","曜日"] : ["Min","Hour","Day","Month","Weekday"];
  return <>
    <label>{translate("cron 式")}<input spellcheck="false" maxlength={256} required value={props.expression}
      aria-invalid={props.preview===null ? "true":"false"} onInput={event=>props.change(event.currentTarget.value)}/></label>
    <dl class="cron-fields">{labels.map((label,i)=><div>
      <dt>{label}</dt><dd>{parts()[i] || "–"}</dd>
    </div>)}</dl>
    {props.preview===null ? <small role="alert">{translate("cron 式を確認してください。")}</small>
      : <small role="status" class="cron-preview"><Clock aria-hidden="true"/>{props.preview===undefined ? translate("読み込み中…")
        : translate("次回 {0}",new Date(props.preview!).toLocaleString(language(),{month:"short",day:"numeric",weekday:"short",hour:"2-digit",minute:"2-digit"}))}</small>}
  </>;
}
