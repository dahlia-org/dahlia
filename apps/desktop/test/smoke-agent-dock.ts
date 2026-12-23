export async function exerciseAgentDock(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean,timeoutMs?:number)=>Promise<void>,
  focused:(selector:string)=>Promise<HTMLElement>,
) {
  const click=async (selector:string,text?:string)=>(await find(selector,text)).click();
  const press=(element:EventTarget,key:string,options:KeyboardEventInit={})=>element.dispatchEvent(
    new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true,...options}));
  const toggle=()=>press(window,'B',{metaKey:true,shiftKey:true});
  const dialog='.editor-dialog[open]';
  const cancel=async ()=>{
    await click(`${dialog} button`,'キャンセル');
    await waitFor(()=>!document.querySelector(dialog));
  };
  const composer='.agents .composer textarea:enabled';
  const input=await find(composer) as HTMLTextAreaElement;
  const previous=input.value;
  await type(composer,'パネルを開いてもこのまま');
  const split=await find('.workspace-split');
  const personalWidth=localStorage.getItem('chat-dock-width');
  const divider=await find('.agent-dock .dock-divider');
  press(divider,'Home');
  await waitFor(()=>divider.ariaValueNow==='320');
  if (localStorage.getItem('chat-dock-width')!==personalWidth) throw new Error('Shared panel width');
  const filter='.agent-dock .agent-filters button';
  await click(filter,'未読');
  await click('.panel-task-summary','今回のタスク');
  await find('.panel-task .agent-task[data-unread=true]','模擬レポート');
  await find('.panel-task .agent-task button','結果を開く');
  await click('.agent-dock .agent-task-toolbar > button','タスクを依頼');
  await find(`${dialog} .agent-sharing input:not(:checked)`);
  await cancel();
  press(await find('#agent-panel-tasks'),'ArrowRight');
  await focused('#agent-panel-events[aria-selected=true]');
  if (document.querySelector('.event-timeline .agent-filters')) throw new Error('Unexpected event filters');
  await click('.agent-dock .event-line','今回のタスク');
  await find('.agent-dock .event-detail','模擬レポート');
  await find('.agent-tabs .agent-count','1');
  await click('#agent-panel-settings');
  await focused('#agent-panel-settings[aria-selected=true]');
  await find('.agent-dock .agent-instructions h2','確認事項');
  const panel='.agent-panel-settings';
  await find(`${panel} .agent-language-hint[hidden]`);
  await click(`${panel} .panel-help`);
  await find(`${panel} .agent-language-hint:not([hidden])`);
  await click(`${panel} .panel-help`);
  const approval=await find(`${panel} .worker-approval select`) as HTMLSelectElement;
  const content=await find('.agent-panel-content');
  if (content.scrollWidth>content.clientWidth+1 || document.querySelector(dialog)) throw new Error('Invalid inline settings layout');
  if (approval.value!=='autoReview' || approval.options.length!==3) throw new Error('Unexpected default worker approval');
  for (const mode of ['fullAccess','ask']) {
    approval.value=mode;
    approval.dispatchEvent(new Event('change',{bubbles:true}));
    await find(`.worker-approval[data-approval=${mode}] [role=status]`,mode==='fullAccess'?'外部への送信や削除':'拒否');
  }
  await click(`${panel} .primary:enabled`,'保存');
  await waitFor(()=>!document.querySelector('.panel-save'));
  const saved=await find(`${panel} .worker-approval[data-approval=ask]`);
  const selectedMode=saved.querySelector('select')?.selectedOptions[0];
  if (selectedMode?.value!=='ask' || selectedMode.label!=='常に確認') throw new Error('Worker approval not refreshed');
  if (saved.scrollWidth>saved.clientWidth+1) throw new Error('Clipped worker approval mode');
  const name=`${panel} input[aria-label="Agent 名"]`;
  await type(name,'保存しない名前');
  press(await find('#agent-panel-settings'),'ArrowLeft');
  await focused('.panel-save');
  await click('.panel-save button','キャンセル');
  if ((await find(name) as HTMLInputElement).value!=='記録係') throw new Error('Name was not restored');
  await click(`${panel} .editor-remove`);
  await find(`${dialog}[aria-label*="記録係"] input[type=checkbox]:not(:checked)`);
  await cancel();
  for (const key of ['soul','memory']) {
    const section=`${panel} [data-setting="agent.${key}"]`;
    await click(`${section} button`,'編集');
    const text=await find(`${section} textarea`) as HTMLTextAreaElement;
    if (!text.value.includes(key==='soul' ? '宿題を整理' : '# MEMORY.md')) throw new Error('Incomplete Agent editor');
    await click(`${section} button`,'プレビュー');
  }
  press(await find('#agent-panel-settings'),'Home');
  await find(`${filter}[aria-pressed=true]`,'未読');
  toggle();
  await find('.dock-toggle[aria-expanded=false]');
  toggle();
  press(await find('.agent-dock .dock-divider[aria-valuenow="320"]'),'Enter');
  await click('#agent-panel-events');
  await find('.agent-dock .event-line','今回のタスク');
  toggle();
  await waitFor(()=>!document.querySelector('.agent-dock'));
  const maximum=split.style.maxWidth;
  split.style.maxWidth='660px';
  await waitFor(()=>split.clientWidth<=660);
  input.focus();
  toggle();
  const selected=await focused('.agent-dock[data-overlay] #agent-panel-events');
  await find('.agents[inert]');
  press(selected,'Escape',{isComposing:true});
  await find('.agent-dock[data-overlay]');
  press(selected,'Escape');
  await waitFor(()=>!document.querySelector('.agent-dock,.agents[inert]'));
  if (document.activeElement!==input) throw new Error(`Agent chat focus lost: ${document.activeElement?.tagName} ${document.activeElement?.className}`);
  split.style.maxWidth=maximum;
  await waitFor(()=>split.clientWidth>=720);
  toggle();
  await click('#agent-panel-tasks');
  await click(filter,'すべて');
  await find('.panel-task-summary','今回のタスク');
  if (!input.isConnected || input.value!=='パネルを開いてもこのまま' || document.querySelector('.chat-dock')) {
    throw new Error('Agent panel replaced the conversation or its draft');
  }
  await type(composer,previous);
}
