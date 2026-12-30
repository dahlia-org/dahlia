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
  await click('.sidebar-automations');
  await click('.automation-list .primary','オートメーションを作成');
  await find('.automation-route','個人チャット');
  await click('.automation-trigger');
  await click('.automation-menu:popover-open button[value=slack]');
  await find('.external-automation','イベントを受け取る Bot が必要です');
  await find('.editor-dialog:has(> form .external-automation) .editor-dialog-actions .primary:disabled');
  await click('.editor-dialog-actions button','キャンセル');
  const owner=await find('.automation-list select:has(option:nth-child(2))') as HTMLSelectElement;
  owner.selectedIndex=1;
  owner.dispatchEvent(new Event('change',{bubbles:true}));
  await click('.automation-list .intake-default');
  await find('.settings-dialog[open] [data-setting="agents.intakeModel"]');
  await click('.settings-dialog .session button:enabled','閉じる');
  await waitFor(()=>!document.querySelector('.settings-dialog[open]'));
  await click('.automation-list > header button');
  await waitFor(()=>!document.querySelector(dialog));
  const previous=input.value;
  await type(composer,'パネルを開いてもこのまま');
  const split=await find('.workspace-split');
  async function checkPanelHeader() {
    const panel=await find('.agent-dock');
    if ((await find('.workspace-bar')).getBoundingClientRect().right>panel.getBoundingClientRect().left+1) {
      throw new Error('Agent panel covers workspace toolbar');
    }
    const toggle=(await find('.dock-toggle[aria-expanded=true]')).getBoundingClientRect();
    const center=toggle.top+toggle.height/2;
    if (getComputedStyle(await find('.agent-panel-tabs')).boxShadow!=='none') throw new Error('Unexpected Agent panel header divider');
    const tabs=panel.querySelectorAll<HTMLElement>('.agent-panel-tabs [role=tab]');
    if (panel.getBoundingClientRect().top!==0 || tabs.length!==2) throw new Error('Missing full-height Agent panel');
    for (const tab of tabs) {
      const rect=tab.getBoundingClientRect();
      const label=tab.querySelector('.truncate');
      if (!tab.ariaLabel || !tab.querySelector('svg') || !!label!==(tab.ariaSelected==='true') ||
          rect.right>toggle.left || Math.abs(rect.top+rect.height/2-center)>0.5 ||
          !tab.contains(document.elementFromPoint(rect.left+rect.width/2,center))) {
        throw new Error('Misplaced Agent panel tab: '+tab.id);
      }
    }
  }
  await checkPanelHeader();
  const personalWidth=localStorage.getItem('chat-dock-width');
  const divider=await find('.agent-dock .dock-divider');
  if (document.querySelector('.agent-tools') || document.querySelector('.agent-pages')?.textContent?.includes('イベント履歴')) {
    throw new Error('Duplicate Agent panel controls');
  }
  press(divider,'Home');
  await waitFor(()=>divider.ariaValueNow==='320');
  if (localStorage.getItem('chat-dock-width')!==personalWidth) throw new Error('Shared panel width');
  await checkPanelHeader();
  if (document.querySelector('.event-timeline .agent-filters')) throw new Error('Unexpected event filters');
  await click('.agent-dock .event-line','今回のタスク');
  await find('.agent-dock .event-detail','模擬レポート');
  await find('.agent-section .agent-count','1');
  press(await find('#agent-panel-events'),'ArrowRight');
  await focused('#agent-panel-settings[aria-selected=true]');
  await click('.schedule-link:enabled');
  await focused('.agent-settings-path button');
  await find('.agent-settings-path strong','オートメーション');
  await find('.automation-status');
  await find('.intake-sources','取り込み元');
  await click('.agent-settings-path button');
  await focused('.schedule-link');
  await click('.agent-heading .agent-settings');
  await focused('#agent-panel-settings[aria-selected=true]');
  const panel='.agent-panel-settings';
  if (document.querySelector(`${panel} .agent-language`)) throw new Error("Unexpected language setting");
  if (document.querySelector('.panel-help')) throw new Error('Unexpected settings help');
  const headings=Array.from(document.querySelectorAll(`${panel} .editor-fields > h3`),item=>item.textContent);
  if (headings.join("/")!=="エージェント/スケジュール/ソウルとメモリー/スキルとツール") throw new Error("Unexpected Bot sections: "+headings);
  await find(`${panel} section:has(.agent-identity) + h3 + section:has(.chat-model) .worker-routing`);
  for (const [detail,label] of [["skills","スキル"],["tools","ツール"]]) {
    const row=await find(`${panel} .agent-files [data-detail="${detail}"]`);
    if (!row.innerText.startsWith(label)) throw new Error("Unexpected setting: "+row.innerText);
  }
  await find(`${panel} .model-label:has(> svg)`,'モデル');
  await find(`${panel} .automation-models + .agent-permission`,'権限レベル');
  const permission='.agent-permission .approval-trigger:enabled';
  const composerMode='.agents .composer .approval-trigger:enabled';
  if (document.querySelector(composerMode)) {
    await click(permission+'[data-approval=autoReview]');
    await click('.agent-permission .approval-picker:popover-open [data-approval=ask]');
    await find(permission+'[data-approval=ask]');
    await click(composerMode+'[data-approval=ask]');
    await click('.composer .approval-picker:popover-open [data-approval=autoReview]');
    await find(permission+'[data-approval=autoReview]');
  }
  await click(`${panel} .model-help`);
  await find(`${panel} .model-help-content:popover-open`,'取り込みには全 Bot 共通のモデル');
  await click(`${panel} .model-help`);
  const modelButton=await find(`${panel} .bot-model .chat-model`);
  modelButton.click();
  await waitFor(()=>modelButton.getAttribute('aria-expanded')==='true');
  const picker=await find('.chat-model-popup:popover-open');
  const trigger=modelButton.getBoundingClientRect();
  if (innerHeight-trigger.bottom>trigger.top && picker.getBoundingClientRect().top<trigger.bottom) throw new Error('Model picker missed available space below');
  press(picker,'Escape');
  await waitFor(()=>!picker.matches(':popover-open'));
  if (document.querySelector('.worker-approval')) throw new Error('Unexpected worker approval setting');
  const content=await find('.agent-panel-content');
  if (content.scrollWidth>content.clientWidth+1 || document.querySelector(dialog)) throw new Error('Invalid inline settings layout');
  const name=`${panel} input[aria-label="Bot 名"]`;
  for (const value of ['名前の変更','記録係']) {
    (await find(name)).focus();
    await type(name,value);
    const next=await find(`${panel} .worker-routing input`);
    next.focus();
    await waitFor(()=>!document.querySelector('.panel-save'));
    await find('.agent-crumb',value);
    if (document.activeElement!==next) throw new Error('Agent autosave lost keyboard focus');
  }
  (await find(name)).focus();
  await type(name,'保存しない名前');
  await click('.panel-save button','キャンセル');
  await waitFor(()=>document.querySelector<HTMLInputElement>(name)?.value==='記録係');
  await click(`${panel} .editor-remove`);
  await find(`${dialog}[aria-label*="記録係"] input[type=checkbox]:not(:checked)`);
  await cancel();
  await find('[data-detail="Memory"] + .agent-dreaming input:enabled');
  const skills='[data-detail="skills"]';
  await find(`section:has(.agent-dreaming) + h3 + section ${skills}`);
  await click('[data-detail=tools]');
  await find('.agent-settings-path [aria-current=page]','ツール');
  await find('.worker-meetings input');
  if (document.querySelector(skills)) throw new Error('Tools did not replace settings');
  await click('.agent-settings-path button');
  await focused('[data-detail=tools]');
  await click(skills);
  await find('.agent-settings-path [aria-current=page]','スキル');
  await find('.folder-skills > button','Finder で開く');
  await find('.folder-skills > small','スキルはありません');
  if (document.querySelector('.agent-panel-settings input')) throw new Error('Unexpected shared skill controls');
  await click('.agent-settings-path button');
  await focused(skills);
  for (const key of ['soul','memory']) {
    const title=key==='soul'?'Soul':'Memory';
    await click('.agent-files button',title);
    await focused('.agent-settings-path button');
    await find('.agent-settings-path [aria-current=page]',title);
    if (document.querySelector('.agent-options,.agent-files,.agent-dreaming,.agent-skill-list')) throw new Error('Settings still visible');
    if (key==='soul') await find('.agent-instructions h2','確認事項');
    const section=`${panel} [data-setting="agent.${key}"]`;
    const card=await find(section);
    const panelBottom=card.closest('.agent-panel-content')!.getBoundingClientRect().bottom;
    if (Math.abs(panelBottom-card.getBoundingClientRect().bottom)>32) throw new Error('Agent file does not fill the panel');
    await click(`${section} button`,'編集');
    const text=await find(`${section} textarea`) as HTMLTextAreaElement;
    if (!text.value.includes(key==='soul' ? '宿題を整理' : '# MEMORY.md')) throw new Error('Incomplete Agent editor');
    if (key==='memory') {
      text.focus();
      await type(`${section} textarea`,'x'.repeat(8001));
      await click('.agent-settings-path button');
      await focused('.panel-save');
      if (text.value.length!==8001 || !text.isConnected) throw new Error('Lost unsaved memory');
      await click('.panel-save button','キャンセル');
      await waitFor(()=>!document.querySelector('.panel-save'));
    } else await click(`${section} button`,'プレビュー');
    await click('.agent-settings-path button');
    await focused(`[data-detail="${title}"]`);
  }
  press(await find('#agent-panel-settings'),'Home');
  await focused('#agent-panel-events[aria-selected=true]');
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
  const headingVisible=()=>!!document.querySelector('.workspace-bar .agent-heading')?.getClientRects().length;
  if (!headingVisible()) throw Error('Bot heading hidden without an overlay');
  input.focus();
  toggle();
  const selected=await focused('.agent-dock[data-overlay] #agent-panel-events');
  await find('.agents[inert]');
  if (headingVisible()) throw Error('Bot heading visible behind the overlay');
  await checkPanelHeader();
  press(selected,'Escape',{isComposing:true});
  await find('.agent-dock[data-overlay]');
  press(selected,'Escape');
  await waitFor(()=>!document.querySelector('.agent-dock,.agents[inert]'));
  if (!headingVisible()) throw Error('Bot heading missing after closing the overlay');
  if (document.activeElement!==input) throw new Error(`Agent chat focus lost: ${document.activeElement?.tagName} ${document.activeElement?.className}`);
  const gear=await find('.workspace-bar .agent-settings');
  gear.focus();
  gear.click();
  const settingsTab=await focused('.agent-dock[data-overlay] #agent-panel-settings[aria-selected=true]');
  if (headingVisible()) throw Error('Bot heading visible behind settings');
  press(settingsTab,'Escape');
  await waitFor(()=>!document.querySelector('.agent-dock') && document.activeElement===gear);
  split.style.maxWidth=maximum;
  await waitFor(()=>split.clientWidth>=720);
  toggle();
  if (!input.isConnected || input.value!=='パネルを開いてもこのまま' || document.querySelector('.chat-dock')) {
    throw new Error('Agent panel replaced the conversation or its draft');
  }
  await type(composer,previous);
  toggle();
  await waitFor(()=>!document.querySelector('.agent-dock'));
  await find('.agent-crumb .agent-avatar[data-mascot="K2"]');
  if (document.querySelector('.view-crumb,.agents .thread-bar') || document.querySelectorAll('aside .thread-create').length!==1) throw new Error('Unexpected agent chat controls');
  press(window,'N',{metaKey:true,shiftKey:true});
  await click('.agent-heading .agent-settings');
  await focused('#agent-panel-settings[aria-selected=true]');
  if (!input.isConnected) throw new Error('Agent conversation replaced');
  await click('.agent-heading .agent-section','受信箱');
  await find('.agents > .agent-tasks .panel-task-summary','今回のタスク');
  if (document.querySelector('.agent-dock,.agents .composer')) throw new Error('Agent tasks did not replace chat');
  await click('.agent-tasks .agent-filters button','未読');
  await find('.agent-tasks .agent-filters [aria-pressed=true]','未読');
  await click('.panel-task-summary','今回のタスク');
  await find('.panel-task .agent-task[data-unread=true]','模擬レポート');
  await find('.panel-task .agent-task button','結果を開く');
  await click('.agents .agent-task-toolbar > button','タスクを依頼');
  await find(`${dialog} .agent-sharing input:not(:checked)`);
  await cancel();
  await click('button[aria-label="戻る"]');
  await find('.agent-tasks .agent-filters [aria-pressed=true]','すべて');
  await click('button[aria-label="戻る"]');
  await find(composer);
}
