import { useEffect, useEffectEvent, useState, useLayoutEffect, useRef, type ReactNode } from "react";
import { Brain, ChevronRight, Smile } from "lucide-react";
import { requestError, translate } from "../language";
import "./agent-dock-settings.css";

type Detail="Soul"|"Memory"|"skills"|"tools";
export type SettingsNavigation={
  page:"settings"|Detail;
  open:(page:Detail|"schedules")=>void;
};

type Props=SettingsNavigation & {
  identity:ReactNode; modelOptions:ReactNode; automation:ReactNode; tools:ReactNode;
  soul:ReactNode; dreaming:ReactNode; memory:ReactNode; skills:ReactNode; actions:ReactNode;
  disabled:boolean; dirty:boolean; loading:boolean; error:string;
  save:()=>Promise<void>; close:()=>void;
};

export function AgentDockSettings({page,open,identity,modelOptions,automation,tools,soul,dreaming,memory,skills,actions,disabled,dirty,loading,error,save,close}:Props) {
  const [saving,setSaving]=useState(false);
  const [failure,fail]=useState("");
  const [typing,setTyping]=useState(false);
  const busy=loading || saving;
  const fields=useRef<HTMLFieldSetElement>(null);
  const restore=useRef<HTMLElement | null>(null);
  useLayoutEffect(()=>{
    if (saving) return;
    const target=restore.current;
    restore.current=null;
    if (document.activeElement===document.body && target?.isConnected) target.focus({preventScroll:true});
  },[saving]);
  async function commit() {
    if (busy || disabled || !dirty) return;
    const active=document.activeElement;
    restore.current=active instanceof HTMLElement && fields.current?.contains(active) ? active : null;
    setSaving(true);
    fail("");
    try { await save(); }
    catch (reason) { fail(requestError(reason)); }
    finally { setSaving(false); }
  }
  const autosave=useEffectEvent(commit);
  useEffect(()=>{
    if (!dirty && failure) fail("");
    if (dirty && !typing && !disabled && !busy && !failure) void autosave();
  },[dirty,typing,disabled,busy,failure]);
  return <form className="details agent-panel-settings" aria-label={translate("Bot の設定")}
    onChangeCapture={event=>{
      const field=event.target;
      setTyping(field.matches('textarea,input:not([type]),input[type=text]') && field===document.activeElement);
    }}
    onBlur={()=>setTyping(false)}
    data-unsaved={dirty || busy || undefined} onSubmit={event=>{event.preventDefault();void commit();}}>
    <fieldset ref={fields} className="editor-fields" disabled={busy}>
      {page==="tools" ? tools : page==="skills" ? skills : page==="Soul" ? soul : page==="Memory" ? <section className="memory-options">{memory}</section> : <>
        <section>{identity}</section>
        <h3>{translate("エージェント")}</h3>
        <section className="agent-options">{modelOptions}</section>
        <h3>{translate("スケジュール")}</h3>
        <section className="agent-options">{automation}</section>
        <h3>{translate("ソウルとメモリー")}</h3>
        <section className="agent-files">
          <button type="button" className="quiet" data-detail="Soul" onClick={()=>open("Soul")}><Smile aria-hidden/>Soul<ChevronRight aria-hidden/></button>
          <button type="button" className="quiet" data-detail="Memory" onClick={()=>open("Memory")}><Brain aria-hidden/>Memory<ChevronRight aria-hidden/></button>
          {dreaming}
        </section>
        <h3>{translate("スキルとツール")}</h3>
        <section className="agent-files">{skills}{tools}</section>
        {actions}
      </>}
    </fieldset>
    {(dirty || busy || error || failure) && <div className="panel-save" data-edit-actions tabIndex={-1}>
      {(failure || error) && <p role="alert">{failure || error}</p>}
      {dirty && <><small>{translate(saving ? "保存中" : "未保存")}</small>
        <button type="button" disabled={busy} onMouseDown={event=>event.preventDefault()} onClick={close}>{translate("キャンセル")}</button>
        {failure && <button className="primary" disabled={disabled || busy}>{translate("再試行")}</button>}</>}
    </div>}
  </form>;
}
