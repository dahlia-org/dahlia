import { ChevronDown, ChevronUp, DoorOpen, MapPin, Users } from "@lucide/solid";
import { createEffect, createSignal, Show } from "solid-js";
import type { Client } from "../../contract/api";
import type { AgendaItem, EventPreview } from "../../contract/calendar";
import { createRequestError, createTranslator } from "../language";

export function Participants(props:{names:string;icon?:boolean}) {
  const t=createTranslator();
  const [overflow,measure]=createSignal(false);
  const [expanded,expand]=createSignal(false);
  let list!:HTMLSpanElement;
  createEffect(()=>props.names,()=>{
    function resize() {
      const long=list.offsetHeight>parseFloat(getComputedStyle(list).lineHeight)+1;
      measure(long);
      if (!long) expand(false);
    }
    resize();
    const observer=new ResizeObserver(resize);
    observer.observe(list);
    return ()=>observer.disconnect();
  });
  return <div class="event-people">{props.icon!==false && <Users aria-label={t("参加者")}/>}
    <div>
      <div class={expanded() ? undefined : "people-preview"}><span ref={list}>{props.names}</span></div>
      {overflow() && <button aria-expanded={expanded() ? "true":"false"} onClick={()=>expand(!expanded())}>
        {expanded() ? <ChevronUp/> : <ChevronDown/>}
        {t(expanded() ? "参加者を折りたたむ" : "参加者をすべて表示")}
      </button>}
    </div>
  </div>;
}

type PreviewProps={api:Pick<Client,"eventPreview">;item:AgendaItem};

export function createEventPreview(props:PreviewProps) {
  const [preview,show]=createSignal<EventPreview>();
  const [error,fail]=createRequestError();
  createEffect(()=>props.item,({event,start})=>{
    let active=true;
    void props.api.eventPreview({event,start}).then(value=>{
      if (active) {show(value);fail("");}
    },reason=>{
      if (active) {show(undefined);fail(reason);}
    });
    return ()=>{active=false;};
  });
  return {preview,error};
}

export function EventBody(props:PreviewProps) {
  const t=createTranslator();
  const {preview,error}=createEventPreview(props);
  return <div class="event-body">
    <Show when={preview()} fallback={error() ? <p role="alert">{error()}</p> : <p role="status">{t("読み込み中…")}</p>}>{info=><>
      {info().location && <p><MapPin aria-label={t("場所")}/>{info().location}</p>}
      {!!info().rooms?.length && <p><DoorOpen aria-label={t("会議室")}/>{info().rooms?.join(" · ")}</p>}
      {info().participants && <Participants names={info().participants}/>}
      {info().description && <div class="event-description">{info().description}</div>}
    </>}</Show>
  </div>;
}
