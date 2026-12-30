import { useEffect, useRef, useState, type ReactNode } from "react";
import { X } from "lucide-react";
import { requestError, translate } from "./language";
import "./editor-dialog.css";

type Props = {
  title: string; heading?:ReactNode; submit: string; close: () => void; save: () => Promise<void>;
  alternative?:{label:string;save:()=>Promise<void>}; actions?:ReactNode; commandEnter?:boolean;
  children: ReactNode; disabled?: boolean; dirty: boolean; error?: string; destructive?: boolean; busy?: boolean; focus?:string;
};

export function EditorDialog({title, heading, submit, close, save, children, disabled, dirty, error, destructive, busy, focus, actions, alternative, commandEnter}: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const [committing, setSaving] = useState(false);
  const saving = committing || busy;
  const [discard, setDiscard] = useState(false);
  const [failure, setFailure] = useState("");
  useEffect(() => {
    const element = dialog.current!;
    element.showModal();
    return () => element.close();
  }, []);
  useEffect(()=>{
    if (!focus) return;
    const target = dialog.current?.querySelector<HTMLElement>(`[data-setting="${CSS.escape(focus)}"]`);
    if (!target) return;
    const section = target.closest("details");
    if (section) section.open=true;
    const control = target.querySelector<HTMLElement>("input:enabled,textarea:enabled,select:enabled,summary") ?? target;
    control.focus({preventScroll:true});
    target.scrollIntoView({block:"center"});
    if (control !== target) return;
    target.classList.add("setting-target");
    const timer = setTimeout(()=>target.classList.remove("setting-target"),3000);
    return ()=>{clearTimeout(timer);target.classList.remove("setting-target");};
  },[focus]);
  function cancel() {
    if (saving) return;
    if (dirty) setDiscard(!discard);
    else close();
  }
  async function commit(run=save) {
    if (disabled || saving || discard) return;
    setSaving(true);
    setFailure("");
    try { await run(); }
    catch (reason) { setFailure(requestError(reason)); }
    finally { setSaving(false); }
  }
  return <dialog ref={dialog} className="editor-dialog" aria-label={title} aria-busy={saving}
    onClick={event => { if (event.target === event.currentTarget) cancel(); }} onCancel={event => {
      if (event.target!==event.currentTarget) return;
      event.preventDefault();
      cancel();
    }}>
    <form className="details" data-unsaved={dirty || saving || undefined} onSubmit={event => { event.preventDefault(); void commit(); }}
      onKeyDown={event=>{
        if (event.defaultPrevented || !commandEnter || !event.metaKey || event.key!=="Enter" || event.nativeEvent.isComposing || event.repeat) return;
        event.preventDefault();
        event.currentTarget.requestSubmit();
      }}>
      <div className="editor-dialog-title">{heading ? <fieldset disabled={saving || discard}>{heading}</fieldset> : <h2>{title}</h2>}
        <button type="button" className="quiet" aria-label={translate("閉じる")} disabled={saving} onClick={cancel}><X/></button>
      </div>
      <fieldset className="editor-fields" disabled={saving || discard}>{children}</fieldset>
      {(failure || error) && <p role="alert">{failure || error}</p>}
      {discard ? <div className="editor-dialog-actions" role="alert">
        {translate("変更を破棄しますか？")}
        <button type="button" autoFocus onClick={() => setDiscard(false)}>{translate("編集を続ける")}</button>
        <button type="button" onClick={close}>{translate("破棄")}</button>
      </div> : <div className="editor-dialog-actions">
        {actions!==undefined ? <fieldset disabled={saving}>{actions}</fieldset> :
          <button type="button" onClick={cancel} disabled={saving} autoFocus={destructive}>{translate("キャンセル")}</button>}
        {alternative && <button type="button" disabled={saving || disabled} onClick={()=>void commit(alternative.save)}>{alternative.label}</button>}
        <button className={destructive ? "editor-remove" : "primary"} disabled={saving || disabled} aria-keyshortcuts={commandEnter ? "Meta+Enter" : undefined}>
          {submit}{commandEnter && <kbd aria-hidden>⌘ ↵</kbd>}
        </button>
      </div>}
    </form>
  </dialog>;
}
