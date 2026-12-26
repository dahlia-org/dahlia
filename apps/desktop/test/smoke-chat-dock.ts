export async function exerciseChatDock(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor:(check:()=>boolean,timeoutMs?:number)=>Promise<void>,
  tab:(name:string)=>Promise<void>,
  type:(selector:string,value:string)=>Promise<void>,
) {
  const click=async (selector:string,text?:string)=>(await find(selector,text)).click();
  const question='.chat-dock .composer textarea:enabled';
  const restored=()=>document.querySelector<HTMLTextAreaElement>(question)?.value==='個人の下書き';
  const shortcut=()=>window.dispatchEvent(new KeyboardEvent('keydown',{key:'B',bubbles:true,metaKey:true,shiftKey:true,cancelable:true}));
  const meeting=await find('input.meeting-title');
  const forward=await find('.window-navigation [aria-label="進む"]:enabled');
  const chatTab=await find('#sidebar-chat[aria-selected=true]');
  await find('aside .thread-directory [data-draft]','個人の下書き');
  await click('.dock-toggle[aria-expanded=false]');
  await find('.chat-dock .dock-thread-title');
  await waitFor(restored);
  const toggle=await find('.dock-toggle[aria-expanded=true]');
  const icon=toggle.querySelector('svg')!;
  const iconBounds=icon.getBoundingClientRect();
  const panelBounds=(await find('.chat-dock')).getBoundingClientRect();
  const toolbarBounds=(await find('.workspace-bar')).getBoundingClientRect();
  if (!iconBounds.width || !iconBounds.height || getComputedStyle(icon).visibility!=='visible' ||
      !toggle.contains(document.elementFromPoint(iconBounds.left+iconBounds.width/2,iconBounds.top+iconBounds.height/2)) ||
      Math.abs(panelBounds.top-toolbarBounds.top)>1) {
    throw new Error('Chat panel close icon is covered or its border does not reach the toolbar');
  }
  const divider=await find('.chat-dock .dock-divider');
  const initial=Number(divider.ariaValueNow);
  const resize=(key:string)=>divider.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));
  resize('Home');
  await waitFor(()=>divider.ariaValueNow==='320');
  const actions=await find('.chat-dock .composer-actions');
  const send=await find('.chat-dock .composer-actions > .primary');
  const add=await find('.chat-dock .composer-add:enabled');
  const model=actions.querySelector<HTMLElement>('.chat-model bdi');
  if (actions.scrollWidth>actions.clientWidth+1 || Math.abs(add.getBoundingClientRect().top-send.getBoundingClientRect().top)>4 ||
      model && (!model.clientWidth || model.scrollWidth>model.clientWidth+1)) {
    throw new Error(`Narrow composer clipped or wrapped: bar ${actions.clientWidth}/${actions.scrollWidth}, label ${model?.clientWidth}/${model?.scrollWidth}`);
  }
  add.click();
  const popup=await find('.chat-dock .chat-options:popover-open .reference-trigger:enabled');
  await waitFor(()=>popup.getBoundingClientRect().right<=innerWidth && !!document.activeElement?.matches('.chat-attach'));
  add.click();
  if (document.querySelector('.workspace-page')!.clientWidth<400) throw new Error('Chat panel obscured the meeting');
  shortcut();
  await find('.dock-toggle[aria-expanded=false]');
  shortcut();
  await find('.chat-dock .dock-divider[aria-valuenow="320"]');
  await waitFor(restored);
  (await find('.chat-dock .dock-divider')).dispatchEvent(new MouseEvent('dblclick',{bubbles:true}));
  await find(`.chat-dock .dock-divider[aria-valuenow="${initial}"]`);
  await click('.chat-dock [aria-label="新しい会話"]:enabled');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>(question)?.value==='');
  await waitFor(()=>!!document.activeElement?.matches(question));
  const drafts='aside .thread-directory [data-draft]';
  await type(question,'パネルの下書き');
  await find(`${drafts}[aria-current=true]`,'パネルの下書き');
  await click(`${drafts}[aria-current=false]:enabled`,'個人の下書き');
  await waitFor(restored);
  await click(`${drafts}[aria-current=false]:enabled`,'パネルの下書き');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>(question)?.value==='パネルの下書き');
  await type(question,'');
  await waitFor(()=>document.querySelectorAll(drafts).length===1);
  if (document.querySelector('.chat-dock :is(.history-trigger,.move-chat,[aria-label="対応済みにする"])')) {
    throw new Error('Panel header kept main chat controls');
  }
  await click(`${drafts}[aria-current=false]:enabled`,'個人の下書き');
  await waitFor(restored);
  await find(`${drafts}[aria-current=true]`,'個人の下書き');
  if (!meeting.isConnected || !forward.matches(':enabled') || !chatTab.matches('[aria-selected=true]') ||
      !document.querySelector('aside .thread-directory') || document.querySelector('.chat-dock .reference-chips')) {
    throw new Error('Panel navigation changed meeting, main history, sidebar or references');
  }
  await click('.chat-dock .expand-chat:enabled');
  await find('.agent-location','チャット');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>('.workspace-page .composer textarea:enabled')?.value==='個人の下書き');
  if (document.querySelector('.chat-dock,.dock-toggle')) throw new Error('Two personal chat editors');
  await click('.window-navigation [aria-label="戻る"]:enabled');
  await find('input.meeting-title');
  await waitFor(restored);
  await tab('会議情報');
  await click('.meeting-info button','会議チャット');
  await find('.workspace-page .chat');
  if (document.querySelector('.chat-dock,.dock-toggle')) throw new Error('Panel over meeting chat');
  await tab('要約');
  await waitFor(restored);
  const shell=await find('.shell');
  const shellWidth=shell.style.width;
  await click('.window-navigation [aria-label="サイドバーを閉じる"]');
  await waitFor(()=>!document.querySelector('aside'));
  shell.style.width='700px';
  await find('.chat-dock[data-overlay]');
  await waitFor(()=>shell.clientWidth===700);
  const settings=await find('.workspace-bar [aria-label="設定"]');
  const settingsBounds=settings.getBoundingClientRect();
  const overlayBounds=(await find('.chat-dock')).getBoundingClientRect();
  if (document.querySelector('.workspace-page')!.clientWidth!==700 || settingsBounds.right>overlayBounds.left || !settings.contains(document.elementFromPoint(
    settingsBounds.left+settingsBounds.width/2,settingsBounds.top+settingsBounds.height/2))) {
    throw new Error('Chat overlay covers workspace Settings');
  }
  settings.focus();
  if (document.activeElement!==settings) throw new Error('Workspace Settings cannot receive focus');
  settings.click();
  await find('.settings-dialog[open]');
  await click('.settings-dialog button','閉じる');
  await waitFor(()=>!document.querySelector('.settings-dialog[open]'));
  const close=await find('.dock-toggle[aria-expanded=true]');
  const closeBounds=close.getBoundingClientRect();
  if (!close.contains(document.elementFromPoint(closeBounds.left+closeBounds.width/2,closeBounds.top+closeBounds.height/2))) {
    throw new Error('Chat overlay close toggle is covered');
  }
  await click('.dock-toggle[aria-expanded=true]');
  await waitFor(()=>!document.querySelector('.chat-dock'));
  await waitFor(()=>!document.querySelector('main')!.style.getPropertyValue('--side-dock-width'));
  shell.style.width=shellWidth;
  await click('.window-navigation [aria-label="サイドバーを開く"]');
  await find('aside');
}
