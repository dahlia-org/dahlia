import { useState } from "react";
import { Archive, FileClock, RotateCw } from "lucide-react";
import { translate, useDisplayLanguage } from "../language";
import { requireCurrentEdit, setEditAside, type EditSnapshot } from "./edit-journal";

type Props = { workspace: string; saved: EditSnapshot; failure: string; reopen: () => Promise<void> };

export function StartupRecovery({workspace, saved, failure, reopen}: Props) {
  useDisplayLanguage();
  const {page} = saved;
  const [title, setTitle] = useState(page?.title ?? "");
  const [note, setNote] = useState(page?.note ?? saved.raw);
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState("");
  const formatted = page?.checkpoint !== undefined;

  async function proceed(archive: boolean) {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      requireCurrentEdit(localStorage, saved);
      const edited = page && (title !== page.title || note !== page.note);
      const raw = edited ? JSON.stringify({...page, title, note}) : saved.raw;
      if (archive) setEditAside(localStorage, workspace, saved, raw);
      else if (edited) localStorage.setItem(saved.key, raw);
      await reopen();
    } catch (reason) {
      setError(translate("一時保存を更新できませんでした。閉じる前に内容をコピーしてください。") + " " + String(reason));
    } finally { setBusy(false); }
  }

  return <main className="recovery-start">
    <div className="canvas-drag electrobun-webkit-app-region-drag"/>
    <section className="details recovery-sheet" aria-busy={busy}>
      <div className="recovery-heading"><FileClock/><h1>{translate("未保存の編集を復元できませんでした。")}</h1></div>
      <p>{translate("編集を退避すると、あとでダッシュボードから内容を確認し、別の会議として保存できます。")}</p>
      <form onSubmit={event => { event.preventDefault(); void proceed(false); }}>
        {page && <label>{translate("ミーティング名")}
          <input value={title} maxLength={120} disabled={busy} onChange={event => setTitle(event.target.value)}/>
        </label>}
        <label>{translate(page ? "メモ" : "未保存の編集")}
          <textarea rows={7} value={note} readOnly={!page || formatted || busy} onChange={event => setNote(event.target.value)}/>
        </label>
        {formatted && <p>{translate("書式を保護するため、ここではメモの本文を変更できません。")}</p>}
        <p role="alert">{error || failure}</p>
        <div className="actions">
          <button type="button" disabled={busy} onClick={() => void proceed(true)}><Archive/>{translate("編集を退避して会議を開く")}</button>
          {page && <button className="primary" disabled={busy}><RotateCw/>{translate("保存を再試行")}</button>}
        </div>
      </form>
    </section>
  </main>;
}
