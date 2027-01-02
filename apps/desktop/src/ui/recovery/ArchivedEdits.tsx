import { createEffect, createSignal, For, Show, untrack } from "solid-js";
import { Archive, ChevronDown, ChevronRight, Copy, FilePlus2, FileText, X } from "@lucide/solid";
import type { Client } from "../../contract/api";
import { createTranslator } from "../language";
import { date } from "../time";
import { archivedEdits, readEdit, removeEdit, saveArchivedCopy, type ArchiveEntry, type EditSnapshot } from "./edit-journal";

type Props={workspace:string;api:Pick<Client,"restoreNoteCopy">;openNote:(id:string)=>void};
type Review={entry:ArchiveEntry;snapshot:EditSnapshot};
const size=5;

export function ArchivedEdits(props:Props) {
  const t=createTranslator();
  const [entries,list]=createSignal<ArchiveEntry[]>([]);
  const [expanded,expand]=createSignal(false);
  const [offset,move]=createSignal(0);
  const [selected,select]=createSignal<Review>();
  const [error,fail]=createSignal("");
  function reload() {
    try {
      const rows=archivedEdits(localStorage,props.workspace);
      list(rows);move(start=>start<rows.length ? start : 0);fail("");
    } catch (reason) {fail(String(reason));}
  }
  function review(entry:ArchiveEntry) {
    try {
      const snapshot=readEdit(localStorage,entry.key);
      if (snapshot) select({entry,snapshot});
      else reload();
    } catch (reason) {fail(String(reason));}
  }
  createEffect(()=>true,()=>untrack(reload));
  return <Show when={!error()} fallback={<p role="alert">{error()} <button onClick={reload}>{t("再試行")}</button></p>}>
    <Show when={entries().length}><section class="archived-edits" aria-label={t("退避した編集")}>
      <button class="archive-toggle" aria-expanded={expanded() ? "true" : "false"} onClick={()=>expand(!expanded())}>
        <Archive/>{t("退避した編集")}<span>{entries().length}</span><ChevronDown/>
      </button>
      <Show when={expanded()}>
        <For each={entries().slice(offset(),offset()+size)}>{entry=>{
          let title;
          try {title=readEdit(localStorage,entry.key)?.page?.title.trim();} catch {}
          return <button class="row" onClick={()=>review(entry)}><FileText/><span class="truncate">{title || t("未保存の編集")}</span>
            <small>{date(entry.time)}</small><ChevronRight/></button>;
        }}</For>
        <Show when={entries().length>size}><div class="paging">
          <button disabled={!offset()} onClick={()=>move(offset()-size)}>{t("前へ")}</button>
          <button disabled={offset()+size>=entries().length} onClick={()=>move(offset()+size)}>{t("次へ")}</button>
        </div></Show>
      </Show>
      <Show when={selected()} keyed>{value=><ReviewEdit {...props} value={value} close={id=>{
        select(undefined);reload();if (id) props.openNote(id);
      }}/>}</Show>
    </section></Show>
  </Show>;
}

function ReviewEdit(props:Props & {value:Review;close:(id?:string)=>void}) {
  const t=createTranslator();
  const {entry,snapshot}=untrack(()=>props.value);
  const {page,raw}=snapshot;
  let copyId=entry.copyId && entry.copyId!==page?.id ? entry.copyId : crypto.randomUUID();
  const note=page?.note ?? raw;
  const title=()=>page?.title.trim() || t("未保存の編集");
  const [plain,asText]=createSignal(!page);
  const [busy,lock]=createSignal(false);
  const [error,fail]=createSignal("");
  const [copied,status]=createSignal("");
  let dialog!:HTMLDialogElement,confirm!:HTMLDialogElement,text!:HTMLTextAreaElement;
  createEffect(()=>true,()=>{dialog.showModal();return ()=>dialog.close();});
  function discard() {
    confirm.close();
    try {removeEdit(localStorage,snapshot);props.close();}
    catch (reason) {fail(String(reason));}
  }
  async function save() {
    if (busy()) return;
    lock(true);fail("");
    try {
      const result=await saveArchivedCopy(props.api,props.workspace,snapshot,copyId,plain(),title());
      if (result.status==="saved") {dialog.close();props.close(result.id);}
      else if (result.status==="invalidFormat") asText(true);
      else if (result.status==="retained") fail(t("会議は保存しましたが、退避した編集は削除できませんでした。"));
      else {
        copyId=crypto.randomUUID();
        fail(t("保存した会議に変更があります。もう一度保存すると、新しい会議を作成します。"));
      }
    } catch (reason) {fail(t("保存できませんでした。 ")+String(reason));}
    finally {lock(false);}
  }
  return <dialog class="recovery-sheet" ref={dialog} aria-labelledby="review-edit-title" aria-busy={busy() ? "true" : "false"}
    onCancel={event=>{if (event.target===dialog) {event.preventDefault();if (!busy()) props.close();}}}>
    <div class="recovery-heading">
      <div><span>{t("退避した編集")} · {date(entry.time)}</span><h2 id="review-edit-title">{title()}</h2></div>
      <button class="quiet" aria-label={t("閉じる")} disabled={busy()} onClick={()=>props.close()}><X/></button>
    </div>
    <p>{plain() ? page ? t("書式を復元できません。本文だけを別の会議に保存し、退避した編集は残します。") :
      t("編集の形式を読み取れません。元のデータをテキストとして保存し、退避した編集は残します。") :
      t("元の会議は変更しません。保存が完了すると、この編集は退避一覧から消えます。")}</p>
    <textarea ref={text} rows={8} readonly aria-label={t(page ? "メモ" : "未保存の編集")} value={note}/>
    <div class="actions recovery-copy">
      <button class="quiet" disabled={!note} onClick={()=>{
        text.select();status(document.execCommand("copy") ? t("コピーしました") : t("選択したテキストを ⌘C でコピーしてください。"));
      }}><Copy/>{t("コピー")}</button><span role="status">{copied()}</span>
    </div>
    <Show when={error()}><p role="alert">{error()}</p></Show>
    <div class="actions recovery-actions">
      <button disabled={busy()} onClick={()=>confirm.showModal()}>{t("退避分を破棄")}</button>
      <dialog class="settings" ref={confirm} aria-label={t("退避分を破棄")}>
        <p>{t("この編集を完全に破棄しますか？ 元の会議は変更されません。この操作は取り消せません。")}</p>
        <div class="actions"><button onClick={()=>confirm.close()}>{t("キャンセル")}</button>
          <button disabled={busy()} onClick={discard}>{t("退避分を破棄")}</button></div>
      </dialog>
      <button class="primary" disabled={busy() || (!note && !page?.title.trim())} onClick={save}>
        <FilePlus2/>{t(busy() ? "保存中" : plain() ? "テキストとして保存" : "別の会議として保存")}
      </button>
    </div>
  </dialog>;
}
