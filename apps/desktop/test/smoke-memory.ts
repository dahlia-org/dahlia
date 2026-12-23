export async function exerciseMemory(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor:(check:()=>boolean)=>Promise<void>,
) {
  const disclosure='.chat .chat-disclosure';
  const sharing='[data-setting="agents.memory"] input';
  const review='[data-setting="agents.memoryReview"] input';
  async function open() {
    (await find('button[aria-label="設定"]')).click();
    (await find('.settings-pages nav button','メモリー')).click();
    const scope=await find('.memory-scope li','記録係');
    if (!scope.clientHeight || scope.scrollWidth>scope.clientWidth+1) throw new Error('Clipped Agent memory scope');
  }
  async function save() {
    (await find('.settings-actions button:enabled','設定を保存')).click();
    await waitFor(()=>!document.querySelector('.settings-dialog[open]'));
  }
  await find(disclosure,'メモリー');
  await open();
  await find('.memory-scope li','対話と自動整理');
  (await find(`${review}:checked:enabled`)).click();
  await find('.memory-scope li','対話のみ');
  await find('.memory-model select:disabled');
  (await find(`${review}:not(:checked):enabled`)).click();
  await find('.memory-model select:enabled');
  (await find(`${sharing}:checked`)).click();
  await find('.memory-scope li','共有なし');
  await find(`${review}:disabled:not(:checked)`);
  await find('.memory-model button:disabled');
  await save();
  await waitFor(()=>!document.querySelector(disclosure));
  (await find('.agent-sidebar-row [aria-label="記録係 の操作"]')).click();
  (await find('.agent-row-menu:popover-open button','Agent の設定')).click();
  await find('.editor-fields small','全 Agent の共有と自動整理を停止中');
  await find('.agent-instructions h2','Preferences');
  (await find('.editor-dialog[open] button','キャンセル')).click();
  await waitFor(()=>!document.querySelector('.editor-dialog[open]'));
  await open();
  await find('.memory-scope li','共有なし');
  (await find(`${sharing}:not(:checked)`)).click();
  await find(`${review}:enabled:checked`);
  await find('.memory-scope li','対話と自動整理');
  await save();
  await find(disclosure,'メモリー');
}
