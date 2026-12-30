export async function exerciseAgentSidebar(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  focused:(selector:string)=>Promise<HTMLElement>,
  stage:"empty"|"draft"|"ready",
) {
  const click=async (selector:string,text?:string)=>(await find(selector,text)).click();
  const gallery='.agent-gallery[open]';
  const editor='.editor-dialog[open]';
  const name='[data-setting="agent.name"] input';
  const cancel=(element:HTMLElement)=>element.dispatchEvent(new Event('cancel',{cancelable:true}));
  const closed=()=>waitFor(()=>!document.querySelector('dialog[open]'));
  if (stage==='empty') {
    await click('.agent-sidebar-start button','テンプレート');
    await focused(`${gallery} input:checked`);
    const list=await find('.agent-templates');
    if (list.querySelectorAll('input').length!==5 || list.scrollWidth>list.clientWidth+1) throw new Error('Invalid template list');
    await click('.agent-templates label','Supervisor');
    await find('.template-preview','オートメーションはありません');
    await click('.gallery-heading button','空の Bot');
    const blank=await focused(`${editor} ${name}`) as HTMLInputElement;
    if (blank.value || document.querySelector('.browse-templates')) throw new Error('Expected empty non-recursive editor');
    cancel(await find(editor));
    await waitFor(()=>!document.querySelector(editor));
    await find('.agent-templates input[value="Supervisor"]:checked');
    await click('.gallery-heading [aria-label="閉じる"]');
    await closed();
    await click('.agent-sidebar-start button','新規作成');
    await focused(`${editor} ${name}`);
    return;
  }
  if (stage==='draft') {
    const original=await find(editor);
    await type(name,'入力途中の名前');
    await type('[data-setting="agent.soul"] textarea','入力途中の役割');
    await click('.browse-templates');
    await click('.agent-templates label','Meeting Follow-up');
    const preview=await find('.template-preview','必要なときだけ');
    if (preview.scrollWidth>preview.clientWidth+1 || preview.querySelectorAll('.template-access li').length!==4) {
      throw new Error('Clipped or incomplete template preview');
    }
    preview.scrollTop=preview.scrollHeight;
    const offset=preview.scrollTop;
    await click('.gallery-actions button','テンプレートを使う');
    const foreground=`${gallery} ~ ${editor}`;
    const title=await focused(`${foreground} ${name}`) as HTMLInputElement;
    if (title.value!=='Meeting Follow-up' || document.querySelector(`${foreground} .browse-templates`)) {
      throw new Error('Expected an independent template draft');
    }
    await find(`${foreground} .template-schedules input:not(:checked)`);
    if (document.querySelector(`${foreground} [data-setting="agent.automation"]`)) throw new Error('Automation belongs in settings');
    await click(`${foreground} .editor-dialog-title button`);
    await waitFor(()=>!document.querySelector(foreground));
    if (!preview.isConnected || offset!==preview.scrollTop) throw new Error('Template preview position lost');
    cancel(await find(gallery));
    await waitFor(()=>!document.querySelector(gallery));
    if (!original.isConnected || original.querySelector<HTMLInputElement>(name)?.value!=='入力途中の名前' ||
      original.querySelector<HTMLTextAreaElement>('[data-setting="agent.soul"] textarea')?.value!=='入力途中の役割') {
      throw new Error('Existing agent draft lost after preview');
    }
    await click(`${editor} .editor-dialog-title button`);
    await click('.editor-dialog-actions button','破棄');
    await closed();
    await find('.agent-sidebar-start');
    return;
  }
  const row='.agent-sidebar-row';
  const heading='.agent-sidebar-heading button';
  const inbox='.sidebar-inbox';
  await find(`${inbox} .agent-count`,'1');
  await find(`${row} [aria-current=true] .agent-avatar[data-mascot="K2"]`);
  await find(`${row} .agent-count`,'1');
  await click(`${heading}[aria-expanded=true]`);
  await find('#sidebar-agents[hidden]');
  await click(`${heading}[aria-expanded=false]`);
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await find(".home");
  const actions=`${row} [aria-label="記録係 の操作"][aria-haspopup=menu]`;
  const menu='.agent-row-menu:popover-open';
  const first=await find(`${row} > button:first-child`,'記録係');
  const press=(item:HTMLElement,key:string)=>item.dispatchEvent(new KeyboardEvent('keydown',{key,shiftKey:key==='F10',bubbles:true,cancelable:true}));
  first.focus();
  press(first,'F10');
  press(await focused(`${menu} button:first-child`),'End');
  press(await focused(`${menu} button:last-child`),'Escape');
  await waitFor(()=>document.activeElement===first && !document.querySelector(menu));
  first.dispatchEvent(new MouseEvent('contextmenu',{clientX:innerWidth-1,clientY:innerHeight-1,bubbles:true,cancelable:true}));
  const bounds=(await find(menu)).getBoundingClientRect();
  if (bounds.bottom>innerHeight || bounds.right>innerWidth) throw new Error('Clipped agent actions');
  await click(`${menu} button`,'Bot を削除');
  const trash=`${editor} input[type=checkbox]`;
  await click(`${trash}:not(:checked)`);
  await find(`${trash}:checked`);
  await click(`${editor} button`,'キャンセル');
  await closed();
  for (const [before,after,mascot] of [['記録係','書記','A1'],['書記','記録係','K2']]) {
    await click(`${row} [aria-label="${before} の操作"][aria-haspopup=menu]`);
    await click(`${menu} button`,'名前とアイコンを変更');
    await focused(`${editor} .identity-only ${name}`);
    await type(`${editor} ${name}`,after);
    await click('.identity-only .avatar-trigger');
    await click(`.identity-only input[value="${mascot}"]`);
    await click(`${editor} .primary:enabled`,'保存');
    await closed();
    await find(`${row} button:has([data-mascot="${mascot}"])`,after);
    await find(".home");
  }
  await click(actions);
  await click(`${menu} button`,'Bot の設定');
  await focused('#agent-panel-settings[aria-selected=true]');
  await find('.agent-panel-settings .editor-remove','Bot を削除');
  if (document.querySelector(editor)) throw Error('Sidebar opened a modal editor');
  await click('.window-navigation button[aria-label="戻る"]:enabled');
  await find(".home");
  await click(inbox);
  await find(`${inbox}[aria-current=true]`);
  await find('.workspace-bar .agent-location:has(svg)','受信箱');
  await find('.workspace-bar .agent-crumb:has(.all-bots)','すべての Bots');
  await find('.agent-tasks .agent-filters [aria-pressed=true]','すべて');
  await find('.agents .agent-task[data-unread=true]','今回のタスク');
  await click('.window-navigation button[aria-label="戻る"]:enabled');
  await find(".home");
  await click('.window-navigation button[aria-label="進む"]:enabled');
  await find(`${inbox}[aria-current=true] .agent-count`,'1');
  await click(`${row} button`,'記録係');
  await find('.workspace-bar .agent-crumb:has(.agent-avatar)','記録係');
  if (document.querySelector('.agent-heading :is(.agent-settings,.agent-section)')) throw Error('Unexpected inbox shortcuts');
  await click('.agent-location','受信箱');
  await find('.workspace-bar .agent-crumb:has(.all-bots)','すべての Bots');
  const top=await find('.agent-location');
  top.dispatchEvent(new PointerEvent('pointerover',{pointerType:'mouse',bubbles:true}));
  await find('.agent-list:popover-open button','チャット');
  const roots=Array.from(document.querySelectorAll('.agent-list:popover-open button')).map(button=>button.querySelector('bdi')?.textContent ?? button.textContent);
  if (roots.join('/')!=='受信箱/Bots/チャット') throw Error('Unexpected top-level destinations');
  await click('.agent-list:popover-open button','Bots');
  await click('.agent-list:popover-open .agent-list:popover-open button','記録係');
  await find('.dock-toggle[aria-expanded=false]');
  await find('aside .thread-section[data-group=chat] .thread-create:enabled:not([aria-description])');
  await click('.agent-location','Bots');
  await find('.agent-list:popover-open .agent-parent','Bots');
  await find('.agents .chat');
  await click('.agent-list:popover-open button','受信箱');
  await click('.agent-tasks .agent-filters button','未読');
  await find('.agent-tasks .agent-filters [aria-pressed=true]','未読');
  await click(inbox);
  await find('.agent-crumb','すべての Bots');
  await find('.agent-tasks .agent-filters [aria-pressed=true]','未読');
  await click(`${row} button`,'記録係');
  await click('.agent-crumb','記録係');
  const allIcon=(await find('.agent-list:popover-open button:has(.all-bots)')).querySelector('.all-bots')!;
  const avatar=await find('.agent-list:popover-open .agent-avatar');
  if (allIcon.getBoundingClientRect().width!==avatar.getBoundingClientRect().width) throw Error('Bot icon sizes differ');
  await click('.agent-list:popover-open button','すべての Bots');
  await find('.agent-crumb','すべての Bots');
  await find('.agent-tasks .agent-filters [aria-pressed=true]','未読');
  await click('.agent-crumb','すべての Bots');
  await click('.agent-list:popover-open button','記録係');
  await find('.workspace-bar .agent-crumb','記録係');
  press(await find('.agent-location','受信箱'),'ArrowDown');
  await click('.agent-list:popover-open button','Bots');
  const bot=await find('.agent-list:popover-open .agent-list:popover-open button','記録係');
  if (bot.closest('.agent-list')!.querySelector('[aria-current=true]')) throw Error('Inbox filter selected in Bots submenu');
  bot.click();
  await find('.workspace-bar .agent-location','Bots');
  await find('.agent-heading > .agent-switcher .agent-crumb','記録係');
  const bar=(await find('.agent-bar')).getBoundingClientRect();
  const settings=(await find('.agent-heading .agent-settings')).getBoundingClientRect();
  const link=(await find('.agent-heading .agent-section','受信箱')).getBoundingClientRect();
  if (Math.abs(bar.right-settings.right)>1 || Math.abs(settings.left-link.right)>8) throw Error('Chat actions not grouped at right edge');
  if (document.querySelector('.workspace-bar #action')) throw Error('Quick recording shown on agent page');
  await find(`${row} [aria-current=true] .agent-count`,'1');
}
