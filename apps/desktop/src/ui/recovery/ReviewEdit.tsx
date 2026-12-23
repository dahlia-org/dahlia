import { useEffect, useRef, useState } from "react";
import { Copy, FilePlus2, X } from "lucide-react";
import type { Client } from "../../contract/api";
import { ConfirmButton } from "../ConfirmButton";
import { translate } from "../language";
import { date } from "../time";
import { removeEdit, requireCurrentEdit, type ArchiveEntry, type EditSnapshot } from "./edit-journal";

type Props = {
  entry: ArchiveEntry; snapshot: EditSnapshot; workspace: string;
  api: Pick<Client, "restoreNoteCopy">; close: (id?: string) => void;
};

export function ReviewEdit({entry, snapshot, workspace, api, close}: Props) {
  const dialog = useRef<HTMLDialogElement>(null);
  const text = useRef<HTMLTextAreaElement>(null);
  const {page, raw} = snapshot;
  const [copyId, setCopyId] = useState(() => entry.copyId && entry.copyId !== page?.id ? entry.copyId : crypto.randomUUID());
  const [plain, setPlain] = useState(!page);
  const [busy, setBusy] = useState(false);
  const [copied, setCopied] = useState("");
  const [error, setError] = useState("");
  const note = page?.note ?? raw;
  const title = page?.title.trim() || translate("未保存の編集");

  useEffect(() => {
    const modal = dialog.current!;
    modal.showModal();
    return () => modal.close();
  }, []);

  function discard() {
    try { removeEdit(localStorage, snapshot); close(); }
    catch (reason) { setError(String(reason)); }
  }

  async function save() {
    if (busy) return;
    setBusy(true);
    setError("");
    try {
      requireCurrentEdit(localStorage, snapshot);
      const copy = {id: copyId, title, note, checkpoint: plain ? undefined : page?.checkpoint};
      const result = await api.restoreNoteCopy({workspace, copy});
      if (result.status === "invalidFormat") { setPlain(true); return; }
      if (result.status === "conflict") {
        setCopyId(crypto.randomUUID());
        setError(translate("保存した会議に変更があります。もう一度保存すると、新しい会議を作成します。"));
        return;
      }
      if (!plain) {
        try { removeEdit(localStorage, snapshot); }
        catch { setError(translate("会議は保存しましたが、退避した編集は削除できませんでした。")); return; }
      }
      close(result.id);
    } catch (reason) { setError(translate("保存できませんでした。 ") + String(reason)); }
    finally { setBusy(false); }
  }

  function copyText() {
    text.current?.select();
    setCopied(document.execCommand("copy") ? translate("コピーしました") : translate("選択したテキストを ⌘C でコピーしてください。"));
  }

  return <dialog className="recovery-sheet" ref={dialog} aria-labelledby="review-edit-title" aria-busy={busy}
    onCancel={event => { event.preventDefault(); if (!busy) close(); }}>
    <div className="recovery-heading">
      <div><span>{translate("退避した編集")} · {date(entry.time)}</span><h2 id="review-edit-title">{title}</h2></div>
      <button className="quiet" aria-label={translate("閉じる")} disabled={busy} onClick={() => close()}><X/></button>
    </div>
    <p>{plain ? page ? translate("書式を復元できません。本文だけを別の会議に保存し、退避した編集は残します。") :
      translate("編集の形式を読み取れません。元のデータをテキストとして保存し、退避した編集は残します。") :
      translate("元の会議は変更しません。保存が完了すると、この編集は退避一覧から消えます。")}</p>
    <textarea ref={text} rows={8} readOnly aria-label={translate(page ? "メモ" : "未保存の編集")} value={note}/>
    <div className="actions recovery-copy">
      <button className="quiet" disabled={!note} onClick={copyText}><Copy/>{translate("コピー")}</button>
      <span role="status">{copied}</span>
    </div>
    {error && <p role="alert">{error}</p>}
    <div className="actions recovery-actions">
      <ConfirmButton disabled={busy} label={translate("退避分を破棄")} accept={discard}
        message={translate("この編集を完全に破棄しますか？ 元の会議は変更されません。この操作は取り消せません。")}/>
      <button className="primary" disabled={busy || (!note && !page?.title.trim())} onClick={save}>
        <FilePlus2/>{busy ? translate("保存中") : translate(plain ? "テキストとして保存" : "別の会議として保存")}
      </button>
    </div>
  </dialog>;
}
