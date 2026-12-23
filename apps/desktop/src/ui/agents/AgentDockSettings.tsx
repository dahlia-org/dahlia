import { useState, type ReactNode } from "react";
import { CalendarClock, ChevronRight } from "lucide-react";
import { requestError, translate } from "../language";
import "./agent-dock-settings.css";

type Props={
  profile:ReactNode; automation:ReactNode; workers:ReactNode; skills:ReactNode;
  soul:ReactNode; memory:ReactNode; actions:ReactNode;
  disabled:boolean; dirty:boolean; loading:boolean; error:string;
  save:()=>Promise<void>; close:()=>void; schedules:()=>void;
};

export function AgentDockSettings({profile,automation,workers,skills,soul,memory,actions,disabled,dirty,loading,error,save,close,schedules}:Props) {
  const [saving,setSaving]=useState(false);
  const [failure,fail]=useState("");
  const busy=loading || saving;
  async function commit() {
    if (busy || disabled || !dirty) return;
    setSaving(true);
    fail("");
    try { await save(); }
    catch (reason) { fail(requestError(reason)); }
    finally { setSaving(false); }
  }
  return <form className="details agent-panel-settings" aria-label={translate("Agent の設定")}
    data-unsaved={dirty || busy || undefined} onSubmit={event=>{event.preventDefault();void commit();}}>
    <fieldset className="editor-fields" disabled={busy}>
      <section>{profile}</section>
      <h3>{translate("自動実行")}</h3>
      <section>{automation}
        <button type="button" className="quiet panel-schedules" disabled={dirty} onClick={schedules}>
          <CalendarClock/>{translate("予定と取り込み")}<ChevronRight/>
        </button>
      </section>
      <h3>{translate("ワーカー")}</h3>
      <section>{workers}</section>
      <h3>{translate("役割とメモリー")}</h3>
      <section>{soul}{skills}{memory}</section>
      {actions}
    </fieldset>
    {(dirty || busy || error || failure) && <div className="panel-save" data-edit-actions tabIndex={-1}>
      {(failure || error) && <p role="alert">{failure || error}</p>}
      {dirty && <><small>{translate("未保存")}</small>
        <button type="button" disabled={busy} onClick={close}>{translate("キャンセル")}</button>
        <button className="primary" disabled={disabled || busy}>{translate("保存")}</button></>}
    </div>}
  </form>;
}
