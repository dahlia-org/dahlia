import { useEffect, useEffectEvent, useState, type ReactNode, type RefObject } from "react";
import { Brain, ChevronRight, Smile } from "lucide-react";
import { requestError, translate } from "../language";
import "./agent-dock-settings.css";

type Props={
  files:RefObject<{soul:boolean;memory:boolean}>;
  profile:ReactNode; automation:ReactNode; workers:ReactNode; skills:ReactNode;
  soul:ReactNode; memory:ReactNode; actions:ReactNode;
  disabled:boolean; dirty:boolean; loading:boolean; error:string;
  save:()=>Promise<void>; close:()=>void;
};

export function AgentDockSettings({files,profile,automation,workers,skills,soul,memory,actions,disabled,dirty,loading,error,save,close}:Props) {
  const [saving,setSaving]=useState(false);
  const [failure,fail]=useState("");
  const [typing,setTyping]=useState(false);
  const busy=loading || saving;
  async function commit() {
    if (busy || disabled || !dirty) return;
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
  return <form className="details agent-panel-settings" aria-label={translate("Agent の設定")}
    onChangeCapture={event=>{
      const field=event.target;
      setTyping(field.matches('textarea,input:not([type=checkbox],[type=radio])') && field===document.activeElement);
    }}
    onBlur={()=>setTyping(false)}
    data-unsaved={dirty || busy || undefined} onSubmit={event=>{event.preventDefault();void commit();}}>
    <fieldset className="editor-fields" disabled={busy}>
      <section>{profile}</section>
      <h3>{translate("自動実行")}</h3>
      <section>{automation}</section>
      <h3>{translate("ワーカー")}</h3>
      <section>{workers}</section>
      <h3>{translate("役割とメモリー")}</h3>
      <section className="agent-files">
        <details open={files.current.soul} onToggle={event=>{files.current.soul=event.currentTarget.open;}}>
          <summary><Smile aria-hidden/>Soul<ChevronRight aria-hidden/></summary>
          {soul}{skills}
        </details>
        <details open={files.current.memory} onToggle={event=>{files.current.memory=event.currentTarget.open;}}>
          <summary><Brain aria-hidden/>Memory<ChevronRight aria-hidden/></summary>
          <div className="memory-options">{memory}</div>
        </details>
      </section>
      {actions}
    </fieldset>
    {(dirty || busy || error || failure) && <div className="panel-save" data-edit-actions tabIndex={-1}>
      {(failure || error) && <p role="alert">{failure || error}</p>}
      {dirty && <><small>{translate(saving ? "保存中" : "未保存")}</small>
        <button type="button" disabled={busy} onMouseDown={event=>event.preventDefault()} onClick={close}>{translate("キャンセル")}</button>
        {failure && <button className="primary" disabled={disabled || busy}>{translate("再試行")}</button>}</>}
    </div>}
  </form>;
}
