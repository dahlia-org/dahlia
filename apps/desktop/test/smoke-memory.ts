export async function exerciseMemory(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor:(check:()=>boolean)=>Promise<void>,
) {
  const disclosure='.chat .chat-disclosure';
  const review='[data-setting="agents.memoryReview"] input';
  async function open() {
    (await find('button[aria-label="設定"]')).click();
    (await find('.settings-pages nav button','メモリー')).click();
    const scope=await find('.memory-scope li','記録係');
    if (!scope.clientHeight || scope.scrollWidth>scope.clientWidth+1) throw new Error('Clipped Agent memory scope');
  }
  async function save() {
    (await find('.settings-dialog .session button:enabled','閉じる')).click();
    await waitFor(()=>!document.querySelector('.settings-dialog[open]'));
  }
  await find(disclosure,'メモリー');
  await open();
  await find('.memory-scope li','対話と自動整理');
  (await find(`${review}:checked:enabled`)).click();
  await find('.memory-scope li','対話のみ');
  await find('.memory-model select:disabled');
  await find('.memory-model button:disabled');
  await save();
  await find(disclosure,'メモリー');
  (await find('.agent-sidebar-row [aria-label="記録係 の操作"]')).click();
  (await find('.agent-row-menu:popover-open button','Agent の設定')).click();
  await find('.editor-fields small','全 Agent の自動整理を停止中');
  (await find('.agent-panel-settings [data-detail="Memory"]')).click();
  await find('.memory-options .agent-instructions','MEMORY.md');
  (await find('#agent-panel-events')).click();
  await open();
  await find('.memory-scope li','対話のみ');
  (await find(`${review}:not(:checked)`)).click();
  await find(`${review}:enabled:checked`);
  await find('.memory-scope li','対話と自動整理');
  await save();
  await find(disclosure,'メモリー');
}
