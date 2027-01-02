import { CalendarDays, X } from "@lucide/solid";
import { createEffect, createMemo, createSignal, Show } from "solid-js";
import type { Client } from "../../contract/api";
import { sameOccurrence, type Occurrence } from "../../contract/calendar";
import { clickedBackdrop } from "../dialog-backdrop";
import { createLanguage, createRequestError, createTranslator } from "../language";
import { createAgenda, Upcoming } from "./Agenda";
import { eventTime } from "./event-time";

type Props={
  api:Pick<Client,"eventMeeting"|"upcoming"|"openCalendarSource"|"eventPreview"|"joinEvent">;
  changes:EventTarget;id:string;source:Parameters<typeof Upcoming>[0]["source"];
  flush:()=>Promise<boolean>;saved:(id:string)=>void;
};

export function LinkMeeting(props:Props) {
  const t=createTranslator();
  const [open,show]=createSignal(false);
  return <>
    <button aria-haspopup="dialog" class="link-meeting" onClick={()=>show(true)}><CalendarDays/>{t("予定を紐付ける")}</button>
    <Show when={open()}><Picker {...props} close={()=>show(false)}/></Show>
  </>;
}

function Picker(props:Props & {close:()=>void}) {
  const {api,changes}=props;
  const agenda=createAgenda(api,changes,()=>true);
  const t=createTranslator(),language=createLanguage();
  const [selection,select]=createSignal<Occurrence>();
  const [busy,lock]=createSignal(false);
  const [error,fail]=createRequestError();
  const current=createMemo(()=>{
    const selected=selection();
    return selected && agenda.page()?.events.find(item=>sameOccurrence(item,selected));
  });
  const time=()=>{
    language();
    const item=current();
    return item && eventTime(item);
  };
  let dialog!:HTMLDialogElement,working=false;
  createEffect(()=>true,()=>{
    dialog.showModal();
    return ()=>dialog.close();
  });
  function close() {
    if (working) return;
    if (selection()) {select(undefined);fail("");}
    else props.close();
  }
  async function link() {
    const item=current(),id=props.id;
    if (!item || working) return;
    working=true;lock(true);fail("");
    try {
      if (!await props.flush()) {props.close();return;}
      if (!dialog.isConnected || current()!==item) return;
      const saved=await api.eventMeeting({id,event:item.event,start:item.start});
      if (dialog.isConnected) {props.saved(saved);props.close();}
    } catch (reason) {if (dialog.isConnected) fail(reason);}
    finally {working=false;if (dialog.isConnected) lock(false);}
  }
  return <div class="agenda"><dialog class="event-sheet" ref={dialog} aria-label={t("予定を紐付ける")}
    onClick={event=>{if (clickedBackdrop(event)) close();}} onCancel={event=>{event.preventDefault();close();}}>
    <div class="event-heading"><h2>{t("予定を紐付ける")}</h2>
      <button class="icon" aria-label={t("閉じる")} disabled={busy()} onClick={close}><X/></button>
    </div>
    <Show when={selection()} fallback={<Upcoming api={api} agenda={agenda} source={props.source} open={select} closePicker={()=>{dialog.close();props.close();}}/>}>
      <Show when={current()} fallback={<p role="status">{t("予定が見つかりません。カレンダーを確認してください。")}</p>}>{item=>
        <><time>{time()}</time><h2>{item().title}</h2>
          <small>{t("会議に紐付けた予定の招待者の名前とメールアドレスは、この Mac に保存します。会議情報から紐付けを解除できます。")}</small></>}
      </Show>
      <Show when={error()}><p role="alert">{error()}</p></Show>
      <div class="event-actions">
        <button disabled={busy()} onClick={close}>{t("キャンセル")}</button>
        <button class="primary" disabled={busy() || !current()} onClick={()=>void link()}>{t("予定を紐付ける")}</button>
      </div>
    </Show>
  </dialog></div>;
}
