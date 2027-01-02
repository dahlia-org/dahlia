import { X } from "@lucide/solid";
import type { JSX } from "@solidjs/web";
import { createEffect, createSignal, Show } from "solid-js";
import { clickedBackdrop } from "./dialog-backdrop";
import { requestError } from "./language-core";
import { createTranslator } from "./language";
import "./editor-dialog.css";

type Props={
  focus?:string;heading?:JSX.Element;alternative?:{label:string;save:()=>Promise<void>};title:string;submit:string;close:()=>void;save:()=>Promise<void>;children:JSX.Element;
  disabled?:boolean;dirty?:boolean;destructive?:boolean;commandEnter?:boolean;actions?:JSX.Element;
};

export function EditorDialog(props:Props) {
  const t=createTranslator();
  const [saving,busy]=createSignal(false);
  const [discard,confirm]=createSignal(false);
  const [failure,fail]=createSignal("");
  let dialog!:HTMLDialogElement,pending=false;
  createEffect(()=>true,()=>{
    dialog.showModal();
    dialog.querySelector<HTMLElement>(`[data-setting="${props.focus ?? "agent.name"}"] input:not([type=radio]), .editor-dialog-actions button`)?.focus();
    return ()=>dialog.close();
  });
  function cancel() {
    if (pending) return;
    if (props.dirty) confirm(!discard());
    else props.close();
  }
  async function commit(save=props.save) {
    if (pending || props.disabled || discard()) return;
    pending=true;busy(true);fail("");
    try {await save();}
    catch (reason) {fail(requestError(reason));}
    finally {pending=false;busy(false);}
  }
  return <dialog ref={dialog} class="editor-dialog" aria-label={props.title} aria-busy={saving() ? "true":"false"}
    onClick={event=>{if (clickedBackdrop(event)) cancel();}}
    onCancel={event=>{if (event.target===dialog) {event.preventDefault();cancel();}}}>
    <form class="details" data-unsaved={props.dirty || saving() || undefined} onSubmit={event=>{event.preventDefault();void commit();}}
      onKeyDown={event=>{
        if (event.defaultPrevented || !props.commandEnter || !event.metaKey || event.key!=="Enter" || event.isComposing || event.keyCode===229 || event.repeat) return;
        event.preventDefault();event.currentTarget.requestSubmit();
      }}>
      <div class="editor-dialog-title"><Show when={props.heading} fallback={<h2>{props.title}</h2>}>{heading=><fieldset disabled={saving() || discard()}>{heading()}</fieldset>}</Show>
        <button type="button" class="quiet" aria-label={t("閉じる")} disabled={saving()} onClick={cancel}><X/></button>
      </div>
      <fieldset class="editor-fields" disabled={saving() || discard()}>{props.children}</fieldset>
      <Show when={failure()}><p role="alert">{failure()}</p></Show>
      <Show when={discard()} fallback={<div class="editor-dialog-actions">
        <Show when={props.actions} fallback={<button type="button" onClick={cancel} disabled={saving()}>{t("キャンセル")}</button>}>
          {actions=><fieldset disabled={saving()}>{actions()}</fieldset>}
        </Show>
        <Show when={props.alternative}>{action=><button type="button" disabled={saving() || props.disabled} onClick={()=>void commit(action().save)}>{action().label}</button>}</Show>
        <button type="submit" class={props.destructive ? "editor-remove":"primary"} disabled={saving() || props.disabled}
          aria-keyshortcuts={props.commandEnter ? "Meta+Enter":undefined}>{props.submit}{props.commandEnter && <kbd aria-hidden="true">⌘ ↵</kbd>}</button>
      </div>}>
        <div class="editor-dialog-actions" role="alert">{t("変更を破棄しますか？")}
          <button type="button" ref={element=>queueMicrotask(()=>element.focus())} onClick={()=>confirm(false)}>{t("編集を続ける")}</button>
          <button type="button" onClick={props.close}>{t("破棄")}</button>
        </div>
      </Show>
    </form>
  </dialog>;
}
