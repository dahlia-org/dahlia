export async function exerciseRecovery(
  find: (selector: string, text?: string) => Promise<HTMLElement>,
  waitFor: (check: () => boolean) => Promise<void>,
  phase: "startup" | "home",
) {
  if (phase === "startup") {
    const archive = await find(".recovery-start button", "編集を退避");
    const field = await find(".recovery-start textarea") as HTMLTextAreaElement;
    if (!field.readOnly || field.value !== "書式のない復旧結果" || field.getBoundingClientRect().top < 28) {
      throw new Error("Missing protected note at startup");
    }
    const journal = document.documentElement.dataset.smokeJournal;
    if (!journal || !localStorage.getItem(journal)?.includes("書式のない復旧結果")) throw new Error("Missing pending note");
    const original = localStorage.getItem(journal);
    const setItem = Storage.prototype.setItem;
    Storage.prototype.setItem = function(key, value) {
      if (key.startsWith(journal + ":backup:")) throw new DOMException("Storage full", "QuotaExceededError");
      setItem.call(this, key, value);
    };
    try {
      archive.click();
      await find(".recovery-start [role=alert]", "一時保存を更新できませんでした");
      if (localStorage.getItem(journal) !== original) throw new Error("Lost pending note when archiving failed");
    } finally { Storage.prototype.setItem = setItem; }
    archive.click();
    await find(".archive-toggle", "退避した編集");
    if (localStorage.getItem(journal) !== null) throw new Error("Archived note still pending");
    return;
  }

  const modal = "dialog.recovery-sheet[open]";
  async function review(title: string) {
    const toggle = await find(".archive-toggle");
    if (toggle.ariaExpanded !== "true") toggle.click();
    (await find(".archived-edits .row", title)).click();
    const preview = await find(modal, title);
    if (preview.scrollWidth > preview.clientWidth) throw new Error("Recovery dialog overflowed");
  }
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await review("書式が壊れた退避");
  (await find(modal + " button.primary", "別の会議として保存")).click();
  (await find(modal + " button.primary:enabled", "テキストとして保存")).click();
  await find(".dahlia-document", "書式のない復旧結果");
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await review("書式が壊れた退避");
  const discard = await find(modal + " .recovery-actions > button", "退避分を破棄");
  discard.click();
  (await find(modal + " dialog[open] button", "キャンセル")).click();
  await waitFor(() => !document.querySelector(modal + " dialog[open]"));
  discard.click();
  (await find(modal + " dialog[open] button", "退避分を破棄")).click();
  await waitFor(() => !document.querySelector(modal) && document.querySelectorAll(".archived-edits .row").length === 1);
  await review("旧形式の退避");
  (await find(modal + ' button[aria-label="閉じる"]')).click();
  await waitFor(() => !document.querySelector(modal));
  await review("旧形式の退避");
  (await find(modal + " button.primary", "別の会議として保存")).click();
  await find(".dahlia-document", "元の会議とは別のメモ");
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await find(".home");
}
