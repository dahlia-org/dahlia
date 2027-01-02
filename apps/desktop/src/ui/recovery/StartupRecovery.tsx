import { createSignal, untrack } from "solid-js";
import { Archive, FileClock, RotateCw } from "@lucide/solid";
import { createTranslator } from "../language";
import { clearSavedEdit, updatePendingEdit, type EditSnapshot } from "./edit-journal";

type Props = {workspace:string;saved:EditSnapshot;failure:string;committed?:boolean;reopen:()=>Promise<void>};

export function StartupRecovery(props:Props) {
  const t=createTranslator();
  const saved=untrack(()=>props.saved);
  const {page}=saved;
  const [title,setTitle]=createSignal(page?.title ?? "");
  const [note,setNote]=createSignal(page?.note ?? saved.raw);
  const [busy,setBusy]=createSignal(false);
  const [error,setError]=createSignal("");
  const formatted=page?.checkpoint!==undefined;

  async function proceed(archive:boolean) {
    if (busy()) return;
    setBusy(true);
    setError("");
    try {
      if (props.committed) clearSavedEdit(localStorage,saved);
      else updatePendingEdit(localStorage,props.workspace,saved,title(),note(),archive);
      await props.reopen();
    } catch (reason) {
      setError(props.committed ? String(reason) : t("一時保存を更新できませんでした。閉じる前に内容をコピーしてください。")+" "+String(reason));
    } finally {setBusy(false);}
  }

  return <main class="recovery-start">
    <div class="canvas-drag electrobun-webkit-app-region-drag"/>
    <section class="details recovery-sheet" aria-busy={busy() ? "true" : "false"}>
      {props.committed ? <>
        <div class="recovery-heading"><FileClock/><h1>{t("会議は保存済みですが、一時保存を消去できません。閉じる前に再試行してください。")}</h1></div>
        <p role="alert">{error() || props.failure}</p>
        <div class="actions"><button class="primary" disabled={busy()} onClick={()=>void proceed(false)}><RotateCw/>{t("再試行")}</button></div>
      </> : <>
        <div class="recovery-heading"><FileClock/><h1>{t("未保存の編集を復元できませんでした。")}</h1></div>
        <p>{t("編集を退避すると、あとでダッシュボードから内容を確認し、別の会議として保存できます。")}</p>
        <form onSubmit={event => { event.preventDefault(); void proceed(false); }}>
          {page && <label>{t("ミーティング名")}
            <input value={title()} maxlength={120} disabled={busy()} onInput={event => setTitle(event.currentTarget.value)}/>
          </label>}
          <label>{t(page ? "メモ" : "未保存の編集")}
            <textarea rows={7} value={note()} readonly={!page || formatted || busy()} onInput={event => setNote(event.currentTarget.value)}/>
          </label>
          {formatted && <p>{t("書式を保護するため、ここではメモの本文を変更できません。")}</p>}
          <p role="alert">{error() || props.failure}</p>
          <div class="actions">
            <button type="button" disabled={busy()} onClick={() => void proceed(true)}><Archive/>{t("編集を退避して会議を開く")}</button>
            {page && <button class="primary" disabled={busy()}><RotateCw/>{t("保存を再試行")}</button>}
          </div>
        </form>
      </>}
    </section>
  </main>;
}
