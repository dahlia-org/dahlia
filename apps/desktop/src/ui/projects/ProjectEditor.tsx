import { createEffect, createSignal, Show, untrack } from "solid-js";
import { Info, X } from "@lucide/solid";
import type { Client } from "../../contract/api";
import type { Project } from "../../contract/library";
import { defaultProjectAppearance } from "../../contract/project-appearance";
import { clickedBackdrop } from "../dialog-backdrop";
import { requestError } from "../language-core";
import { createTranslator } from "../language";
import { AppearancePicker, ProjectMark } from "./ProjectMark";
import "../editor-dialog.css";

type Props={
  api:Pick<Client,"project"|"removeProject">;project?:Project;
  close:()=>void;done:(id?:string)=>void;
};

export function ProjectEditor(props:Props) {
  const t=createTranslator();
  const expected=untrack(()=>props.project);
  const initial=expected?.appearance ?? defaultProjectAppearance;
  const [appearance,change]=createSignal(initial);
  const [name,rename]=createSignal(expected?.name ?? "");
  const [instructions,describe]=createSignal(expected?.instructions ?? "");
  const [confirm,ask]=createSignal<"discard"|"remove">();
  const [error,fail]=createSignal("");
  const [busy,lock]=createSignal(false);
  const dirty=()=>name()!==(expected?.name ?? "") || instructions()!==(expected?.instructions ?? "") ||
    appearance().icon!==initial.icon || appearance().color!==initial.color;
  const title=()=>t(expected ? "プロジェクトを編集" : "新規プロジェクト");
  let dialog!:HTMLDialogElement;
  let saving=false;
  createEffect(()=>true,()=>{dialog.showModal();return ()=>dialog.close();});
  createEffect(confirm,mode=>{if (mode) dialog.querySelector<HTMLButtonElement>(".editor-dialog-actions button")?.focus();});
  function close() {dialog.close();props.close();}
  function cancel() {
    if (saving) return;
    if (confirm()) ask(undefined);
    else if (dirty()) ask("discard");
    else close();
  }
  async function commit(remove=false) {
    if (saving || (remove ? !expected || confirm()!=="remove" : confirm() || !dirty() || !name().trim())) return;
    saving=true;lock(true);fail("");
    try {
      let id:string|undefined;
      if (remove && expected) await props.api.removeProject({id:expected.id,expected});
      else id=await props.api.project({id:expected?.id,expected,name:name(),instructions:instructions(),appearance:appearance()});
      dialog.close();props.done(id);
    } catch (reason) {ask(undefined);fail(requestError(reason));}
    finally {saving=false;lock(false);}
  }
  return <dialog class="editor-dialog" ref={dialog} aria-label={title()} aria-busy={busy() ? "true" : "false"}
    onCancel={event=>{event.preventDefault();cancel();}} onClick={event=>{if (clickedBackdrop(event)) cancel();}}>
    <form class="details" data-unsaved={dirty() || busy() ? "" : undefined}
      onSubmit={event=>{event.preventDefault();void commit();}}>
      <div class="editor-dialog-title"><h2>{title()}</h2>
        <button type="button" class="quiet" aria-label={t("閉じる")} disabled={busy()} onClick={cancel}><X/></button>
      </div>
      <fieldset class="editor-fields" disabled={busy() || !!confirm()}>
        <div class="project-name">
          <button type="button" class="project-icon" popovertarget="project-appearance" aria-label={t("アイコンと色")}>
            <ProjectMark appearance={appearance()}/>
          </button>
          <div id="project-appearance" class="project-popover" popover="auto" role="group" aria-label={t("アイコンと色")}>
            <AppearancePicker value={appearance()} change={change}/>
          </div>
          <input autofocus required name="name" maxlength={120} value={name()} aria-label={t("プロジェクト名")}
            placeholder={t("プロジェクト名")} onInput={event=>rename(event.currentTarget.value)}/>
        </div>
        <div class="project-description">
          <label for="project-description">{t("プロジェクトの説明")} <small>{t("任意")}</small></label>
          <button type="button" class="project-help" popovertarget="project-help" aria-label={t("プロジェクトの説明について")}><Info/></button>
          <div id="project-help" class="project-popover" popover="auto">
            {t("このプロジェクトに属するミーティングを要約するとき、AI はここに書かれた背景や目的を考慮します。")}
          </div>
          <textarea id="project-description" name="instructions" value={instructions()} onInput={event=>describe(event.currentTarget.value)}
            placeholder={t("例：新製品の発売に向けて、開発と営業の進捗を共有するプロジェクト")}/>
        </div>
        <Show when={expected}><div class="project-delete">
          <button type="button" onClick={()=>ask("remove")}>{t("プロジェクトを削除")}</button>
        </div></Show>
      </fieldset>
      <Show when={error()}><p role="alert">{error()}</p></Show>
      <Show when={confirm()} fallback={<div class="editor-dialog-actions">
        <button type="button" disabled={busy()} onClick={cancel}>{t("キャンセル")}</button>
        <button class="primary" disabled={busy() || !dirty() || !name().trim()}>{t(expected ? "変更を保存" : "プロジェクトを作成")}</button>
      </div>}>{mode=><div class="editor-dialog-actions" role="alert">
        {mode()==="remove" ? t("「{0}」を削除しますか？ 会議は残り、プロジェクトの所属が外れます。",expected!.name) : t("変更を破棄しますか？")}
        <button type="button" disabled={busy()} onClick={cancel}>{t(mode()==="remove" ? "キャンセル" : "編集を続ける")}</button>
        <button class="editor-remove" type="button" disabled={busy()} onClick={()=>mode()==="remove" ? commit(true) : close()}>
          {t(mode()==="remove" ? "プロジェクトを削除" : "破棄")}
        </button>
      </div>}</Show>
    </form>
  </dialog>;
}
