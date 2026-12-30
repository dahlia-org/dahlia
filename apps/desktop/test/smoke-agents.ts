import type { exercisePackageIntake } from "./smoke-intake";
import type { exerciseMemory } from "./smoke-memory";
import type { exerciseAgentDock } from "./smoke-agent-dock";
import type { exerciseAgentSidebar } from "./smoke-agent-sidebar";
import type { Client } from "../src/contract/api";

export async function exerciseAgents(
  find: (selector: string, text?: string) => Promise<HTMLElement>,
  type: (selector: string, value: string) => Promise<void>,
  waitFor: (check: () => boolean, timeoutMs?:number) => Promise<void>,
  withModel: boolean,
  packageIntake: typeof exercisePackageIntake,
  memory: typeof exerciseMemory,
  agentDock: typeof exerciseAgentDock,
  agentSidebar: typeof exerciseAgentSidebar,
  slide:(index:number,label:string)=>Promise<void>,
) {
  const dialog = '.editor-dialog[open]:not(:has(~ .agent-gallery[open]))';
  const trace=(window as Window & {smokeTrace?:(input:{step:string;recordingSignals?:boolean;holdAgentTurns?:boolean})=>Promise<void>}).smokeTrace!;
  const close = () => waitFor(() => !document.querySelector(dialog));
  async function focused(selector:string) {
    await find(selector);
    try { await waitFor(()=>!!document.activeElement?.matches(selector)); }
    catch (error) {
      const active=document.activeElement;
      throw new Error(`Expected focus on ${selector}, got ${active?.tagName}.${active?.className} (key window: ${document.hasFocus()})`,{cause:error});
    }
    return document.activeElement as HTMLElement;
  }
  const modelPopup='.chat-model-popup:popover-open';
  async function chooseModel(trigger:string,account:string,model:string,effort?:"低"|"高") {
    await click(`${trigger}:enabled`);
    await click(`${modelPopup} .account-option[aria-label="${account}"]`);
    await click(`${modelPopup} .model-option[aria-description="${model}"]`);
    if (effort) await slide(effort==="低" ? 1 : 2,effort);
    await waitFor(()=>!document.querySelector(modelPopup));
  }
  async function click(selector:string,label?:string) {
    const element = await find(selector,label);
    if (element.matches(':disabled')) throw new Error(`Disabled Agent action: ${selector} ${label ?? ''}`);
    element.click();
  }
  async function openBot() {
    const name=(await find('.agent-crumb bdi')).innerText;
    (await find('.agent-location','受信箱')).dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown',bubbles:true,cancelable:true}));
    await click('.agent-list:popover-open button','Bots');
    await click('.agent-list:popover-open .agent-list:popover-open button',name);
    await find('.agent-location','Bots');
  }
  async function filterInbox(value:string) {
    const button=`.agent-tasks .agent-filters button[value=${value}]`;
    await click(button);
    await find(`${button}[aria-pressed=true]`);
  }
  async function openSources() {
    await click('.agent-settings-path button');
    await click('[data-detail=schedules]:enabled');
    await find('.intake-sources');
  }
  async function openRuns() {
    await click('.agent-settings-path button');
    await click('.schedule-link:enabled');
    await find('.automation-status');
  }
  async function editAgent() {
    document.querySelector<HTMLButtonElement>('.dock-toggle[aria-expanded=false]')?.click();
    await click('#agent-panel-settings');
    await click('.schedule-link:enabled');
    await click('.agent-task-toolbar .automation-status');
    await find(`${dialog} .editor-fields`);
  }
  async function holdIntroduction() {
    await trace({step:'defer introduction',holdAgentTurns:true});
    await click(`${dialog} details:has(.agent-greeting) summary`);
    await find(`${dialog} .agent-greeting small`,'test / test');
    await click(`${dialog} .agent-greeting input:not(:checked)`);
  }
  async function releaseIntroduction(cancel:boolean) {
    const status=await find('.chat-running[role=status]','最初のメッセージは待機中');
    if (status.scrollWidth>status.clientWidth+1 || document.querySelector('.chat article')) throw new Error('Invalid pending introduction');
    if (cancel) {
      await click('.chat-running button','予約を取り消す');
      await waitFor(()=>!status.isConnected);
    }
    await trace({step:cancel?'cancel introduction':'resume introduction',holdAgentTurns:false});
  }
  async function chooseTemplate(name:string) {
    if (!document.querySelector('.agent-gallery[open]')) await click('.browse-templates');
    await click('.agent-templates label',name);
    await find('.template-preview h3',name);
    await click('.gallery-actions button','テンプレートを使う');
    await focused(`${dialog} [data-setting="agent.name"] input`);
    await click(`${dialog} details:has(.template-schedules) summary`);
  }
  await agentSidebar(find,type,waitFor,focused,'empty');
  const creation=await find(`${dialog} .new-agent`);
  if (creation.querySelector('.agent-language,.worker-tools,.worker-routing,.agent-instructions') || creation.scrollWidth>creation.clientWidth+1) throw new Error('Unexpected creation fields or overflow');
  await find(`${dialog} .primary[aria-keyshortcuts="Meta+Enter"]:disabled`);
  await agentSidebar(find,type,waitFor,focused,'draft');
  await click('.agent-sidebar-start button','新規作成');
  await chooseTemplate('Meeting Follow-up');
  await find('.template-schedules label', '録音の開始・停止時刻');
  await find('.template-schedules input:not(:checked)');
  await type(`${dialog} input[aria-label="Bot 名"]`, '記録係');
  const purpose = `${dialog} textarea[aria-label="Bot の目的"]`;
  if (!(await find(purpose) as HTMLTextAreaElement).value.includes('参加者向けのフォローアップ文案')) throw new Error('Missing template instructions');
  await type(purpose, '会議の宿題を整理');
  const automaticField = `${dialog} [data-setting="agent.unattendedModel"]`;
  await find(`${automaticField} .chat-model`, '未選択');
  if (withModel) {
    await chooseModel(`${automaticField} .chat-model`,'test','test / test');
    await find(`${automaticField} .chat-model`, 'test');
    await holdIntroduction();
  }
  (await find(`${dialog} textarea`)).dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',metaKey:true,bubbles:true,cancelable:true}));
  await close();
  await find('.agent-crumb','記録係');
  await find('.dock-toggle[aria-expanded=false]');
  await find('aside .thread-section[data-group=chat] .thread-create:enabled');
  await find('aside .thread-tail .thread-count');
  if (document.querySelector('.agent-dock')) throw Error('Bot panel opened automatically');
  if (withModel) {
    await releaseIntroduction(false);
    await find('.chat article[data-role=assistant]','まずは宿題を整理しましょう');
  }
  await editAgent();
  if (document.querySelector('.agent-language')) throw new Error('Unexpected reply language setting');
  const identity=await find('.agent-identity');
  if (identity.scrollWidth>identity.clientWidth+1) throw new Error('Agent name overflow');
  const portrait = '.avatar-trigger .agent-avatar';
  const chosen = '.agent-avatar[data-mascot="K2"]';
  await find(`${portrait}[data-mascot="H2"]`);
  await click('.avatar-trigger');
  await waitFor(()=>{
    const images = document.querySelectorAll<HTMLImageElement>('.avatar-choices img');
    return images.length===20 && Array.from(images).every(image=>image.naturalWidth>0);
  });
  const choices = await find('.avatar-choices');
  const tile = (await find('.avatar-choices .agent-avatar')).getBoundingClientRect();
  if (tile.width<28 || Math.abs(tile.width-tile.height)>1 || choices.scrollWidth>choices.clientWidth+1 ||
    document.querySelectorAll('.avatar-colors input').length!==9) throw new Error(`Invalid avatar picker layout ${tile.width}×${tile.height}`);
  await click('.avatar-choices input[value="K2"]');
  await click('.avatar-colors input[value="#b5e3d8"]');
  await find(`.avatar-trigger ${chosen}`);
  const selectedColor=await find('.avatar-colors input:checked');
  selectedColor.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));
  await waitFor(()=>!document.querySelector('.avatar-options') && document.activeElement?.matches('.avatar-trigger')===true);
  if (document.querySelectorAll('.agent-skill-list input:checked').length !== 2) throw new Error('Missing skills');
  await click('.agent-instructions button', '編集');
  const soul = (await find('.agent-instructions textarea') as HTMLTextAreaElement).value;
  if (!soul.startsWith('# 記録係\n\n会議の宿題を整理\n\n') || !soul.includes('Meeting Follow-up') ||
      !soul.includes('## 禁止事項') || soul.includes('参加者向けのフォローアップ文案')) throw new Error('Unexpected initial SOUL.md');
  await type('.agent-instructions textarea', '## 確認事項\n\n- 宿題を整理');
  await click('.agent-instructions button', 'プレビュー');
  await find('.agent-instructions h2', '確認事項');
  await find('.agent-instructions h2', 'Preferences');
  await click('.worker-routing input:checked');
  await find('.worker-routing small','手動タスクのモデル');
  await click('.worker-tools input[type=checkbox]');
  await find('.worker-tools header', '0/4');
  await find('.worker-meetings [data-lock=paused] input[value=get_meetings]:disabled');
  await click('.worker-tools input[type=checkbox]');
  await type('.worker-tools textarea', 'get_*, mcp__dahlia__query_projects');
  await find('.worker-tools header', '1/4');
  await find('.worker-meetings [data-lock=pattern] input[value=get_meeting_transcript]:disabled');
  await click('.worker-meetings input[value=query_projects]:enabled:not(:checked)');
  await waitFor(()=>(document.querySelector('.worker-tools textarea') as HTMLTextAreaElement).value==='get_*');
  await type('.worker-tools textarea', '');
  await click('.worker-meetings input[value=get_meeting_transcript]:enabled:checked');
  await click('.worker-tools input[type=checkbox]');
  await click('.worker-tools input[type=checkbox]');
  await find('.worker-tools header', '3/4');
  await find('.worker-meetings input[value=get_meeting_transcript]:enabled:not(:checked)');
  const options=await find('.worker-meetings');
  if (!options.clientWidth || options.scrollWidth>options.clientWidth+1) throw new Error('Worker access layout clipped');
  if (withModel) {
    await click('.worker-meetings input[value=get_meeting_transcript]:enabled:not(:checked)');
  }
  await click('.editor-fields > label', '自動実行を有効にする');
  {
    const label=await find('.editor-fields > label','メモリーの自動整理（Dreaming）');
    await waitFor(()=>!!label.querySelector('input:enabled:not(:checked)'));
    label.click();
    await waitFor(()=>!!label.querySelector('input:checked'));
  }
  await click(`${dialog} .primary:enabled`, 'Bot を保存');
  await close();
  const heading=await find('.workspace-bar .agent-heading', '記録係');
  await find('.workspace-bar .agent-location','Bots');
  const nav=(await find('.window-navigation')).getBoundingClientRect();
  const rect=heading.getBoundingClientRect();
  if (document.querySelector('.agents > .agent-heading') || rect.left<nav.right ||
      Math.abs(rect.top+rect.height/2-nav.top-nav.height/2)>1) throw new Error('Misplaced agent heading');
  for (const control of heading.querySelectorAll('button')) {
    if (!control.closest('.electrobun-webkit-app-region-no-drag')) throw new Error('Agent heading control starts native window drag');
  }
  if (heading.querySelector('.agent-more,button[aria-label="その他"]')) throw Error('Unexpected Bot options');
  const root=await find('.agent-location');
  root.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown',bubbles:true,cancelable:true}));
  const parent=await find('.agent-list:popover-open .agent-parent','受信箱');
  parent.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowRight',bubbles:true,cancelable:true}));
  const child=await find('.agent-list:popover-open .agent-list:popover-open button','記録係');
  if (child.closest('.agent-list')!.querySelector('[aria-current=true]')) throw Error('Bot chat selected in inbox submenu');
  const typography=(node:HTMLElement)=>{
    const {fontSize,fontWeight,letterSpacing}=getComputedStyle(node);
    return [fontSize,fontWeight,letterSpacing].join('/');
  };
  if (parent.closest('.agent-list')!.clientWidth!==child.closest('.agent-list')!.clientWidth ||
      parent.offsetHeight!==child.offsetHeight || parent.offsetHeight!==30 ||
      parent.querySelector("svg")!.getBoundingClientRect().width!==child.querySelector(".agent-avatar")!.getBoundingClientRect().width) throw Error('Inconsistent Bot menu dimensions');
  if (typography(parent)!==typography(child)) throw Error('Inconsistent Bot menu typography');
  root.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));
  await waitFor(()=>!document.querySelector('.agent-list:popover-open'));
  if (withModel) {
    await find('.chat article[data-role=assistant]','まずは宿題を整理しましょう');
    await find('.agent-sidebar-row [aria-current=true]','記録係');
    if (document.querySelector('aside .thread-section[data-group=chat] [aria-current=true]')) throw new Error('Duplicate current Agent conversation');
    await find('.chat .steer-label','最初のメッセージ');
    const greeting=await find('.chat .work-label','最初のメッセージ');
    if (!greeting.querySelector('.agent-avatar') || greeting.closest('button') || greeting.querySelector('.work-duration')) throw new Error('Invented greeting activity');
    localStorage.setItem('smoke-agent-window','open');
    await window.smokeBot.detach();
    await find('.chat-elsewhere','この会話は別ウィンドウで開いています。');
    await waitFor(()=>localStorage.getItem('smoke-agent-window')==='ready');
    window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
    await find('.home');
    await click('.agent-sidebar-row [aria-label="記録係 の操作"]');
    await click('.agent-row-menu:popover-open button','Bot の設定');
    await focused('#agent-panel-settings[aria-selected=true]');
    await find('.chat-elsewhere','この会話は別ウィンドウで開いています。');
    await click('#agent-panel-events');
    await trace({step:'agent notification',recordingSignals:true});
    await click('.workspace-bar .review-shortcut');
    await click('.review-shortcuts:popover-open button','記録係');
    await waitFor(()=>!document.querySelector('.review-shortcuts:popover-open'));
    localStorage.setItem('smoke-review-open','yes');
    await waitFor(()=>localStorage.getItem('smoke-agent-window')!=='ready',20_000);
    const result=localStorage.getItem('smoke-agent-window');
    if (result!=='approved') throw new Error('Agent window: '+result);
    localStorage.removeItem('smoke-agent-window');
    localStorage.removeItem('smoke-review-open');
    await waitFor(()=>!document.querySelector('.workspace-bar .review-shortcut'));
    await find('.chat article[data-role=assistant]','録音終了の合図を確認しました');
    const history='.chat .related-chats[aria-label="回答のない Bot の操作履歴"]';
    await click(`${history} .related-toggle[aria-expanded=false]`);
    await click(`${history} .work-toggle[aria-expanded=false]`,'回答に失敗');
    const activity=await find(`${history} .chat-operation[data-state=declined] summary`,'受信箱を確認');
    if (!activity.innerText.includes('見送り') || activity.scrollWidth>activity.clientWidth) throw new Error('Missing declined notice activity');
    await click(`${history} .related-toggle[aria-expanded=true]`);
    await find('.approval-trigger[data-approval=autoReview]');
  }
  await click("#agent-panel-events");
  await agentDock(find,type,waitFor,focused);
  await agentSidebar(find,type,waitFor,focused,'ready');
  await memory(find,waitFor);
  await editAgent();
  if (document.querySelector('.agent-greeting')) throw new Error('Introduction offered on an existing agent');
  await click('.avatar-trigger');
  await find('.avatar-colors input[value="#b5e3d8"]:checked');
  await click('.avatar-choices input[value="A1"]');
  await click(`${dialog} button`,'キャンセル');
  await click('.editor-dialog-actions button','破棄');
  await close();
  await find('.agent-sidebar-row [aria-current=true] .agent-count', '1');
  await click('#agent-panel-events');
  await find('.event-line', '今回のタスク');
  if (document.querySelector('.event-timeline .agent-filters')) throw new Error('Unexpected event filters');
  if (withModel) {
    await find('.event-timeline div.event-line','録音終了時');
    await click('.event-timeline button.event-line','録音開始時');
    await find('.event-timeline button.event-line[aria-expanded=true]','録音開始時');
    await find('.event-detail .review-signal','合図のテスト会議');
    const hint=await find('.event-detail .signal-tasks button','前回の議題');
    if (!hint.clientHeight || hint.scrollWidth>hint.clientWidth+1) throw new Error('Clipped related task');
    hint.click();
    await find('.chat article[data-role=assistant]','議題を整理しました');
    await click('button[aria-label="戻る"]');
    await find('.event-timeline button.event-line','録音開始時');
    if (!document.querySelector('.event-detail')) await click('.event-timeline button.event-line','録音開始時');
    await find('.event-detail .signal-tasks button','前回の議題');
    await click('.event-detail > button','対応済みにする');
    await click('.event-detail dialog[open] button','キャンセル');
    await click('.event-detail > button','対応済みにする');
    await click('.event-detail dialog[open] button','対応済みにする');
    await find('.event-timeline div.event-line','録音開始時');
  }
  await click('.event-line', '今回のタスク');
  await find('.event-detail .agent-task[data-unread=true]', '模擬レポート');
  await find('.agent-sidebar-row [aria-current=true] .agent-count', '1');
  await find('.agents .composer');
  await find('.event-timeline .event-line','今回のタスク');
  const switcher=await find('.agent-crumb');
  switcher.dispatchEvent(new PointerEvent('pointerover',{pointerType:'mouse',bubbles:true}));
  await find(`.agent-list:popover-open ${chosen}`);
  const menu=await find('.agent-list:popover-open');
  if (menu.innerText.includes('受信箱') || menu.innerText.includes('すべての Bots') || !menu.querySelector('button:first-child .agent-avatar')) throw new Error('Unexpected Agent switcher layout');
  switcher.click();
  await waitFor(()=>!document.querySelector('.agent-list:popover-open'));
  await click('.sidebar-inbox');
  await find(`.agent-task-meta ${chosen}`);
  await find('.agent-task[data-unread=true]', '今回のタスク');
  await find('.agent-task .task-model',withModel ? '自動実行 · test / test' : '自動実行 · 未設定');
  await filterInbox('unread');
  await click('.agent-task button', '既読にする');
  await find('.agent-tasks .empty', '未読はありません');
  await waitFor(()=>!document.querySelector('.agent-sidebar .agent-count'));
  await filterInbox('all');
  await click('.agent-task button', '未読に戻す');
  await find('.sidebar-inbox .agent-count','1');
  await find('.agent-task[data-unread=true]');
  await click('.agent-task button', '結果を開く');
  await find('.chat article[data-role=assistant]', '模擬レポート');
  await find('.worker-status[data-settled=true]', '対応済み');
  if (withModel) {
    if (document.querySelector('.agents .approval-trigger')) throw new Error('Unexpected task approval picker');
    await editAgent();
    await click('.worker-meetings input[value=get_meeting_transcript]:enabled:checked');
    await click(`${dialog} .primary:enabled`,'Bot を保存');
    await close();
    await waitFor(()=>!document.querySelector('.agents .approval-trigger'));
    await find('.worker-status[data-settled=true]');
  }
  await click('.worker-status button', 'チャットに戻す');
  await find('.worker-status[data-settled=false]');
  if (document.querySelector('aside .thread-option[data-current=true]')) throw new Error('Bot chat listed in the sidebar');
  await find('.agent-sidebar-row [aria-current=false]','記録係');
  await click('.agents .thread-bar button','Bot のチャットに戻る');
  await find('.agent-sidebar-row [aria-current=true]','記録係');
  if (withModel) await find('.chat article[data-role=assistant]','まずは宿題を整理しましょう');
  else await find('.agent-welcome','記録係');
  if (document.querySelector('.worker-status,aside .thread-option[data-current=true]')) throw new Error('Worker replaced direct Agent conversation');
  await click('.window-navigation button[aria-label="戻る"]:enabled');
  await click('.worker-status[data-settled=false] button:enabled', '対応済みにする');
  await find('.worker-status[data-settled=true]', '対応済み');
  await click('button[aria-label="戻る"]');
  await find('.agent-task[data-unread=false]', '今回のタスク');
  await click('button[aria-label="進む"]');
  await find('.chat article', '模擬レポート');
  await click('.agent-heading .agent-section','受信箱');
  await click('.agents .agent-task-toolbar button', 'タスクを依頼');
  await find(`${dialog} .agent-sharing input:not(:checked)`);
  const shared=await find(`${dialog} .agent-sharing small`,'会議の詳細・参加者・要約・予定の招待先（メールアドレスを含む）');
  if (shared.innerText.includes('確定文字起こし')) throw new Error('Blocked transcript included in task consent');
  await click(`${dialog} .agent-sharing input`);
  await find(`${dialog} .agent-sharing input:checked`);
  await click(`${dialog} button`, 'キャンセル');
  await close();
  await click('.panel-task-summary','今回のタスク');
  await click('.agent-task button', '追加で依頼');
  await type('.task-response textarea', '期限を確認');
  await click('.task-response button.primary:enabled');
  await find('.agent-task[data-notice=question]', '締切はいつですか？');
  await find('.agent-task .task-model','手動依頼 · ');
  await find('.task-response small','手動タスクのモデル');
  await find('.task-response button.primary:disabled');
  await type('.task-response textarea', '明日');
  await filterInbox('unread');
  await click('.panel-task-summary','締切はいつですか？');
  await click('.agent-task button', '見送る');
  await click('.agent-task dialog[open] button', 'キャンセル');
  await filterInbox('all');
  await click('.panel-task-summary','締切はいつですか？');
  const answer = await find('.task-response textarea') as HTMLTextAreaElement;
  if (answer.value !== '明日') throw new Error('Lost task reply draft');
  const enter = (options: KeyboardEventInit) => answer.dispatchEvent(new KeyboardEvent('keydown', {key:'Enter', bubbles:true, cancelable:true, ...options}));
  if (!enter({isComposing:true}) || !enter({shiftKey:true}) || enter({})) throw new Error('Incorrect IME or newline handling');
  await find('.agent-task[data-notice=suggestion]', '下書きを作りますか？');
  await click('.agent-task button', '採用して続ける');
  await find('.agent-task[data-notice=report]', '採用した提案の下書き');
  await click('.agent-task button', '追加で依頼');
  await type('.task-response textarea', 'もう一度');
  await click('.task-response button.primary:enabled');
  await click('.agent-task[data-notice=suggestion] button', '見送る');
  await find('.panel-task:has(.agent-task[data-unread=false]) .task-badge', '見送り済み');
  await openBot();
  await find('.dock-toggle[aria-expanded=false]');
  await click('.agent-heading .agent-settings');
  await click('.schedule-link:enabled');
  const status = '.agent-task-toolbar .automation-status';
  await click(status,withModel ? 'test / test' : '未選択');
  const field = `${dialog} .automation-model[data-kind="unattended"]`;
  const model = `${field} .chat-model`;
  if (withModel) {
    const destination = 'fixture / reasoning · 高';
    await waitFor(()=>document.activeElement?.matches(model)===true);
    await click('.worker-routing input:not(:checked)');
    await find('.worker-routing small','送信前に確認');
    await click(`${model}:enabled`);
    await click(`${modelPopup} .account-option[aria-label="fixture"]`);
    await click(`${modelPopup} .model-option[aria-description="fixture / reasoning"]`);
    await find(`${modelPopup} .chat-reasoning input[max="2"]`);
    await slide(2,'高');
    const picked = await find(model,'高');
    if (!picked.ariaLabel?.includes(destination)) throw new Error(`Wrong automation choice: ${picked.ariaLabel}`);
    await click(model);
    (await find(modelPopup)).dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));
    await waitFor(()=>!document.querySelector(modelPopup));
    await click(`${field} .model-help`);
    await find(`${field} .model-help-content:popover-open`,'取り込みには全 Bot 共通のモデル');
    await click(`${field} .model-help`);
    if (document.querySelector(`${dialog} .editor-dialog-actions[role=alert]`)) throw new Error('Escape also closed the parent editor');
    if (document.querySelector(`${dialog} [data-kind="intake"]`)) throw new Error('Unexpected per-bot intake model');
    await find(model,'高');
    const fields = await find(`${dialog} .editor-fields`);
    if (fields.scrollWidth>fields.clientWidth+1) throw new Error('Automation settings overflow');
    await click(`${dialog} .primary:enabled`, 'Bot を保存');
    await close();
    await find(`${status} bdi`,destination);
    await openSources();
    await click('.intake-default','取り込みのモデル');
    const intake='.settings-dialog [data-setting="agents.intakeModel"] .chat-model';
    await chooseModel(intake,'fixture','fixture / reasoning','低');
    await find(intake,'低');
    await click('.settings-dialog .session button:enabled','閉じる');
    await find('.intake-default','fixture / reasoning · 低');
    await openRuns();
    const composerModel='.agents .composer .chat-model';
    await find(composerModel,'高');
    await click(composerModel+':enabled');
    await slide(1,'低');
    await find(`${status} bdi`,'fixture / reasoning · 低');
    await click(composerModel+':enabled');
    await slide(2,'高');
    await find(`${status} bdi`,destination);
    await click(status);
    await find('.worker-routing input:checked');
    await find(model,'高');
    await click(model);
    await click(`${modelPopup} .model-default`,'未選択に戻す');
    await waitFor(()=>!document.querySelector(modelPopup));
    const reset = await find(`${model} bdi`,'未選択');
    if (reset.innerText !== '未選択' || !reset.clientWidth || !reset.clientHeight) {
      throw new Error(`Hidden model choice: ${reset.innerText} ${reset.clientWidth} × ${reset.clientHeight}`);
    }
    if (document.querySelector(`${model} span`)) throw new Error('Reset kept the automation effort');
    await click(`${dialog} .editor-dialog-actions button`,'キャンセル');
    await click(`${dialog} .editor-dialog-actions button`,'破棄');
    await close();
    await find(`${status} bdi`,destination);
  } else {
    await click(`${model}:enabled`);
    const guidance = await find(`${modelPopup} [role=alert]`,'AI アカウント');
    if (!guidance.clientWidth || !guidance.clientHeight) throw new Error(`Missing setup guidance: ${guidance.clientWidth} × ${guidance.clientHeight}`);
    const retry = await find(`${modelPopup} [role=alert] button:enabled`,'再試行');
    if (!retry.clientWidth || !retry.clientHeight) throw new Error('Missing model reload action');
    guidance.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));
    await waitFor(()=>!document.querySelector(modelPopup));
    await click(`${dialog} .editor-dialog-actions button`,'キャンセル');
    await close();
  }
  await click('.agent-task-toolbar button', 'オートメーションを作成');
  await click('.automation-timing');
  await click('.automation-menu:popover-open button[value=once]');
  await find('.automation-options input[type="datetime-local"]');
  if (document.querySelector('.automation-name, .automation-route')) throw Error("Unexpected schedule fields on a reminder");
  await find(`${dialog} .primary:disabled`);
  await type(`${dialog} textarea`, '明日の準備');
  await click(`${dialog} .primary:enabled`, '作成');
  await close();
  const reminder = '.agent-task.reminder';
  await find(reminder, '明日の準備');
  await click(`${reminder} button`, '編集');
  await find('.automation-trigger:disabled');
  await type(`${dialog} textarea`, '明日の会議資料を確認');
  await click(`${dialog} .primary:enabled`, '保存');
  await close();
  await find(reminder, '明日の会議資料を確認');
  await click(`${reminder} button`, '取り消す');
  await click(`${reminder} dialog[open] button`, '取り消す');
  await waitFor(() => !document.querySelector(reminder));
  await click('.agent-task-toolbar button', 'オートメーションを作成');
  await click('.automation-timing');
  const trigger=await find('.automation-menu:popover-open');
  if (Array.from(trigger.querySelectorAll('button[value]'),o=>o.textContent).join()!=="一度だけ,毎時,毎日,平日,毎週,カスタム cron,アプリ内イベント") throw Error("Unexpected timing options");
  const bot=await find('.automation-editor select[aria-label="Bot"]') as HTMLSelectElement;
  if (bot.selectedOptions[0]?.textContent!==(await find('.agent-crumb bdi')).innerText) throw new Error("Wrong default automation Bot");
  await click('.automation-menu:popover-open button[value=weekly]');
  await find('.automation-options label','曜日');
  await find('.automation-options input[type=time]');
  await click('.automation-menu:popover-open button[value=cron]');
  await find('.cron-fields','1-5');
  await find('.cron-preview','次回');
  await type('.automation-options input[maxlength="256"]','0 25 * * *');
  await find('.automation-options [role=alert]','cron 式');
  await click('.automation-menu:popover-open button[value=event]');
  const eventSelector='.automation-options select[aria-label="イベント"]';
  const recording=await find(eventSelector) as HTMLSelectElement;
  if (Array.from(recording.options,o=>o.text).join()!=="録音開始時,録音停止時" || recording.value!=="started" ||
    document.querySelector('.automation-options input[type=time], .cron-fields')) throw Error("Unexpected recording events");
  await find(`${dialog} .automation-disclosure`, '録音開始時刻');
  if (document.querySelector('.automation-editor input[type=checkbox]')) throw Error("Unexpected recording start consent");
  recording.value = 'finished';
  recording.dispatchEvent(new Event('change', {bubbles: true}));
  await type(`${dialog} textarea`, '初回の指示');
  await find(`${dialog} .automation-disclosure`, '録音の開始・停止時刻');
  await find(`${dialog} .automation-disclosure`, '必要なときだけ');
  if (document.querySelector('.automation-editor input[type=checkbox]')) throw Error("Unexpected recording stop consent");
  await find(`${dialog} .automation-route`, 'ホームチャットで実行');
  if (document.querySelector('.automation-editor .chat-model, .automation-route select')) throw Error("Unexpected model or chat picker");
  if (!withModel) await find('.automation-editor small', '停止状態で保存');
  await click(`${dialog} .primary:enabled`);
  await close();
  await find('.agent-task-meta','会議名・時刻・ID を送信');
  if (withModel) await click('.agent-task button', '一時停止');
  await find(withModel ? '.agent-task button:enabled' : '.agent-task button:disabled', '再開');
  await click('.agent-task button', '編集');
  if ((await find(eventSelector) as HTMLSelectElement).value!=="finished") throw Error("Lost recording stop event");
  await find('.automation-disclosure','開始・停止時刻');
  await click('.automation-timing');
  await click('.automation-menu:popover-open button[value=daily]');
  await find('.automation-options input[type=time]');
  if (document.querySelector(eventSelector+', .automation-disclosure, .automation-editor input[type=checkbox]')) throw Error("Unexpected event settings");
  await type(`${dialog} textarea`, '変更済み');
  await click(`${dialog} .primary:enabled`, '保存');
  await close();
  await find('.agent-task', '変更済み');
  await find('.agent-task button', '再開');
  await click('.agent-sidebar-heading button[aria-label="Bot を作成"]');
  await chooseTemplate('Account Analyst');
  await find('.template-schedules label', '08:00');
  await find('.template-schedules label', '直近20件');
  await click(`${dialog} .editor-dialog-title button`);
  await close();
  await chooseTemplate('Action Item Tracker');
  await find('.template-schedules label', 'work/action-items.md');
  await find('.template-schedules input:not(:checked)');
  await click(`${dialog} .editor-dialog-title button`);
  await close();
  await chooseTemplate('Meeting Prep');
  await click('.template-schedules label', '直近3件');
  await type(`${dialog} input[aria-label="Bot 名"]`, '一時テスト');
  if (withModel) {
    await chooseModel(`${automaticField} .chat-model`,'test','test / test');
    await holdIntroduction();
  }
  await click(`${dialog} .primary:enabled`, 'Bot を作成');
  await close();
  await find('.agent-crumb', '一時テスト');
  if (withModel) await releaseIntroduction(true);
  await find('.agent-welcome', '一時テスト');
  await click('.starter-list button', '平日9時');
  const question = '.composer textarea[aria-label="質問"]';
  const composer = await find(question) as HTMLTextAreaElement;
  await waitFor(() => composer.value.includes('平日9時') && document.activeElement === composer);
  if (document.querySelector('.chat article, .tool-review')) throw new Error('Suggestion sent without confirmation');
  if (withModel) {
    const prompt = composer.value;
    for (const allow of [false, true]) {
      if (allow) await type(question, prompt);
      await click('.composer button.primary:enabled', '質問を送信');
      await find('.tool-review .review-heading', '一時テスト');
      if (!allow) {
        await click('.sidebar-inbox');
        await find('.sidebar-inbox[aria-current=true]');
        await click('.workspace-bar .review-shortcut');
        const shortcut=await find('.review-shortcuts:popover-open button','一時テスト');
        await waitFor(()=>document.activeElement===shortcut);
        shortcut.click();
        await find('.agents .chat');
      }
      await find('.tool-review .review-content', '朝の準備 · 平日 · 09:00');
      await find('.tool-review .review-content', '自動実行は停止中');
      await click('.tool-review button:enabled', allow ? 'オートメーションを作成' : '拒否');
      await find('.chat article[data-role=assistant]', allow ? '予定を保存しました' : '保存しませんでした');
      await waitFor(()=>!document.querySelector('.workspace-bar .review-shortcut'));
    }
  } else await type(question, '');
  await click('.agent-heading .agent-settings');
  await click('.schedule-link:enabled');
  await find('.agent-task', '会議の24時間前');
  await find('.agent-task', '停止中');
  if (withModel) {
    await find('.agent-task', '朝の準備');
    const schedules = Array.from(document.querySelectorAll<HTMLElement>('.agent-task'));
    if (schedules.length !== 2 || schedules.some(item => !item.innerText.includes('停止中'))) throw new Error('Unexpected schedule state');
  }
  await editAgent();
  await click(`${dialog} .editor-fields .editor-remove`);
  const trash = `${dialog}[aria-label*="削除"] input[type=checkbox]`;
  await click(trash);
  await find(`${trash}:checked`);
  await click(`${dialog} button`, 'キャンセル');
  await click(`${dialog} .editor-fields .editor-remove`);
  await find(`${trash}:not(:checked)`);
  await click(`${dialog} .editor-dialog-actions .editor-remove`);
  await close();
  await find('.agent-location', 'チャット');
  await click('.agent-sidebar-row > button[aria-description="記録係"]');
  await find('.agent-crumb', '記録係');
  await click('.agent-heading .agent-settings');
  await click('.schedule-link:enabled');
  await find('.agent-task', '変更済み');
  if (withModel) {
    await openSources();
    await packageIntake(find,type,waitFor,'prepare');
  }
  await editAgent();
  await click('.package-actions button', 'パッケージを書き出す');
  await find(`.package-identity ${chosen}`);
  if (withModel) await find('.agent-sharing','取り込みの条件と一致後の指示');
  await click('.package-tabs button', 'ファイル · 4');
  await find('.package-preview pre', '確認事項');
  const files = await find('.package-preview select') as HTMLSelectElement;
  files.value = 'bot.json';
  files.dispatchEvent(new Event('change', {bubbles:true}));
  await find('.package-preview pre', '変更済み');
  if (withModel) {
    const preview=await find('.package-preview pre','example.org');
    if (/private@example.net|fixture.cloud.databricks.com|system.ai.gmail/.test(preview.innerText)) throw new Error('Local intake settings in archive');
  }
  await click(`${dialog} .primary:enabled`, '保存先を選択');
  await find('.package-actions');
  await click(`${dialog} button`, 'キャンセル');
  await close();
  if (withModel) {
    await openSources();
    await packageIntake(find,type,waitFor,'exported');
  }
  await click('.agent-sidebar-heading button[aria-label="Bot を作成"]');
  await click('.browse-templates');
  await click('.gallery-heading button', 'パッケージを読み込む');
  await find('.package-identity', '記録係');
  await find(`.package-identity ${chosen}`);
  await click(`${dialog} button`, 'キャンセル');
  await close();
  await click('.gallery-heading button', 'パッケージを読み込む');
  await click('.package-policy summary');
  await find('.package-policy dd', 'action-items');
  await click('.template-schedules input:not(:checked)');
  await type(`${dialog} input[aria-label="Bot 名"]`, '取り込みの確認');
  await click(`${dialog} .primary:enabled`, '停止状態で追加');
  await close();
  await find('.agent-crumb', '取り込みの確認');
  await click('.agent-heading .agent-settings');
  await click('.schedule-link:enabled');
  await find('.agent-task', '変更済み');
  await find('.agent-task', '停止中');
  if (withModel) {
    await openSources();
    await packageIntake(find,type,waitFor,'imported');
    await openRuns();
  }
  // Specialized timings from existing Bots remain editable, but aren't creation options.
  async function editExisting(botName:string,trigger:"calendar"|"rollingReview") {
    const api=(window as Window & {smokeRequests?:Client}).smokeRequests!;
    const agent=(await api.agents({})).find(row=>row.name===botName)!.id;
    const {unattended}=await api.agentModels({id:agent});
    const prompt="既存の設定 "+trigger;
    await api.schedule({agent,trigger,prompt,expectedAutomatic:unattended,...(trigger==="calendar"
      ? {minutes:0,calendar:{dailyAt:"08:00",acceptedOnly:false}} : {minutes:540})});
    const row=await find('.agent-task',prompt);
    Array.from(row.querySelectorAll('button')).find(button=>button.textContent==='編集')!.click();
    await click('.automation-timing');
    const timing=await find('.automation-menu:popover-open');
    if (!timing.querySelector(`button[value="${trigger}"][aria-pressed=true]`) || timing.querySelectorAll('button[value]').length!==7) throw Error("Lost specialized timing");
  }
  await editExisting('取り込みの確認','calendar');
  await type(`${dialog} textarea`, '予定の確認');
  await click('.calendar-rule label','今日の残り');
  await find('.calendar-rule [role=alert]','通知を1つ以上');
  await click('.calendar-rule label','今後7日間');
  const weekday=await find('.calendar-rule select') as HTMLSelectElement;
  if (weekday.value!=='2' || (await find('.calendar-rule input[type=time]') as HTMLInputElement).value!=='08:00') throw new Error('Weekly defaults');
  weekday.value='6';
  weekday.dispatchEvent(new Event('change',{bubbles:true}));
  await click('.calendar-rule label','会議の前');
  await type('.calendar-rule input[type=number]','168');
  await find('.calendar-rule [role=alert]','30分前は 0.5');
  await type('.calendar-rule input[type=number]','0.5');
  await find(`${dialog} .automation-disclosure`,'過去の要約は送りません');
  await find(`${dialog} small`, '停止状態で保存');
  await click('.calendar-rule label','承諾した予定だけ');
  await click(`${dialog} .primary:enabled`);
  await close();
  const signal=await find('.agent-task','毎週金曜日 08:00 · 会議の30分前 · 承諾した予定だけ');
  const editSignal=Array.from(signal.querySelectorAll('button')).find(button=>button.textContent==='編集');
  if (!editSignal) throw new Error('Missing calendar schedule');
  editSignal.click();
  await find('.calendar-rule label','承諾した予定だけ');
  if (document.querySelectorAll('.calendar-rule input:checked').length!==3 || (await find('.calendar-rule select') as HTMLSelectElement).value!=='6') throw new Error('Lost calendar timing');
  await click(`${dialog} button`,'キャンセル');
  await close();
  await click('.calendar-disabled button','カレンダー設定を開く');
  await find('.settings-pages [data-category="calendar"]:not([hidden])','今後 7 日の予定');
  await click('.settings-dialog button','閉じる');
  await waitFor(()=>!document.querySelector('.settings-dialog[open]'));
  await editAgent();
  await click('.package-policy summary');
  await find('.package-policy dd', 'summary-editor');
  await click(`${dialog} .editor-fields .editor-remove`);
  await click(`${dialog} .editor-dialog-actions .editor-remove`);
  await close();
  await find('.agent-location', 'チャット');
  await click('.agent-sidebar-row > button[aria-description="記録係"]');
  await find('.agent-crumb', '記録係');
  await click('.agent-heading .agent-settings');
  await click('.schedule-link:enabled');
  await editExisting('記録係','rollingReview');
  await type(`${dialog} textarea`, '継続確認');
  await click(`${dialog} .primary:enabled`);
  await close();
  await click('.review-list', '初回の確認前');
  await type(`${dialog} textarea`, '- [ ] 宿題を整理');
  await click(`${dialog} button`, 'プレビュー');
  await click('.review-item', '宿題を整理');
  await find('.review-item input:checked');
  await click(`${dialog} .primary:enabled`, '保存');
  await close();
  const list = await find('.agent-task', '継続確認');
  const remove = Array.from(list.querySelectorAll('button')).find(button=>button.textContent==='オートメーションを削除');
  if (!remove) throw new Error('Missing list schedule');
  remove.click();
  await click('dialog[open] button', 'オートメーションを削除');
  await waitFor(()=>!list.isConnected);
  window.smokeBot.views();
  await click('.agent-views .review-list', '未完了 0件');
  await find('.review-item input:checked');
  await click(`${dialog} button`, 'キャンセル');
  await close();
  if (withModel) {
    await click('.agent-crumb');
    await click('.agent-list:popover-open button','記録係');
    await find('.chat .worker-status, .chat .agent-welcome, .chat article[data-role=assistant]');
    const chatModel='.agents .composer .chat-model';
    await chooseModel(chatModel,'test','test / test');
    await find(chatModel,'test');
    await type(question,'ヘルパーに点検を頼む');
    await click('.composer button.primary:enabled','質問を送信');
    await find('.tool-review .review-heading','ヘルパーに依頼');
    await find('.tool-review pre','旅程の確認項目を挙げて');
    await find('.tool-review .review-content','test / worker · 中');
    await find('.tool-review .review-disclosure','test / test');
    const running=await find('.work-log[data-state=running] .work-toggle[aria-expanded=true] [aria-label="記録係"]');
    const liveHeading=running.closest('button')!;
    if (liveHeading.innerText.includes('記録係') || !running.querySelector('.agent-avatar') || !liveHeading.querySelector('[role=timer]') || document.querySelector('.chat-running [role=timer]')) throw new Error('Missing or duplicate live heading');
    await find('.chat-operation[data-state=running][open] summary','ヘルパーに依頼');
    if (document.querySelector('.helper-activity')) throw new Error('Helper started without approval');
    await click('.tool-review button.primary','ヘルパーに依頼');
    await find('.worker-wait','旅程の点検');
    await find('.helper-stop:enabled','中止');
    const activeHelper=await find('.helper-row[data-status=running] [role=timer]');
    if (!activeHelper.closest('.helper-activity')?.previousElementSibling?.textContent?.includes('ヘルパーに点検を頼む')) throw new Error('Misplaced pending helper');
    await click('.worker-wait button:enabled','待機だけ終了');
    await find('.chat article[data-role=assistant]','点検は続いています');
    await click('.helper-row .helper-open','旅程の点検');
    const reader=await find('dialog.helper-reader[open]','旅程の点検');
    const sourceName=reader.querySelector('.helper-back bdi')?.textContent;
    if (!sourceName || !reader.matches(':modal')) throw new Error('Missing request breadcrumb');
    await find('.helper-reader .helper-state [role=status]','完了');
    await find('.helper-reader .helper-detail','乗車時刻を確認しましょう');
    if (reader.querySelector('.helper-stop') || reader.scrollWidth>reader.clientWidth+1) throw new Error('Stale helper controls or clipped dialog');
    await click('.helper-reader .helper-back');
    await waitFor(()=>!reader.isConnected && !!document.activeElement?.matches('.helper-open'));
    const worked=await find('.work-log[data-state=answered] .work-toggle[aria-expanded=false]','で完了');
    if (worked.innerText.includes('記録係')) throw new Error('Agent name duplicated in history');
    if (!worked.querySelector('.agent-avatar') || worked.scrollWidth>worked.clientWidth+1) throw new Error('Clipped or missing work heading');
    worked.click();
    await click('.chat-operation[data-state=completed] summary','ヘルパーに依頼');
    const detail=await find('.chat-operation[open] .operation-info','実行方法：回答を待機');
    if (!detail.innerText.includes('delegate_task') || /旅程|travel-check/.test(detail.innerText)) throw new Error('Unexpected helper details');
    worked.click();
    await waitFor(()=>!document.querySelector('.chat-operation'));
    const helper=await find('.helper-row[data-status=completed] .helper-preview','旅程の確認項目を挙げて');
    const group=helper.closest('.helper-activity');
    const finished=group?.querySelector('.related-state time')?.getAttribute('datetime');
    if (!finished || !Number.isFinite(Date.parse(finished)) || !group?.previousElementSibling?.textContent?.includes('点検は続いています') ||
      document.querySelectorAll('.helper-row').length!==1 || document.querySelector('.helper-activity[data-direction=history]')) throw new Error('Detached helper result');
    await click('.helper-activity .related-toggle[aria-expanded=true]');
    await waitFor(()=>!document.querySelector('.helper-row'));
    await click('.helper-activity .related-toggle[aria-expanded=false]');
    const helperOpen=await find('.helper-open[aria-haspopup=dialog]','旅程の点検');
    const preview=await find('.helper-preview','旅程の確認項目を挙げて');
    if (preview.scrollWidth>preview.clientWidth+1 || !preview.clientHeight || helperOpen.scrollWidth>helperOpen.clientWidth+1) throw new Error('Clipped helper result');
    await type(question,'準備を別のタスクに依頼');
    helperOpen.click();
    const helperDetail=await find('.helper-reader[open] .helper-detail','確認項目は出発駅と乗車時刻です');
    await find('.helper-prompt','旅程の確認項目を挙げて');
    const answer=await find('.helper-answer nav','1 / 2');
    const copyPage=await find('.helper-answer button[aria-label="このページをコピー"]');
    const nextPage=await find('.helper-answer button[aria-label="次のページ"]');
    if (Math.abs(copyPage.getBoundingClientRect().top-nextPage.getBoundingClientRect().top)>2) throw new Error('Misaligned helper actions');
    if (answer.scrollWidth>answer.clientWidth+1 || !answer.clientHeight || document.querySelector('.helper-answer')?.textContent?.includes('南口')) throw new Error('Invalid answer page');
    helperDetail.scrollTop=helperDetail.scrollHeight;
    await click('.helper-answer button[aria-label="次のページ"]:enabled');
    await find('.helper-answer p','到着駅の出口は南口です');
    await find('.helper-answer nav','2 / 2');
    await find('.helper-answer button[aria-label="次のページ"]:disabled');
    await click('.helper-answer button[aria-label="このページをコピー"]');
    await find('.helper-answer .chat-copy[data-status=copied]');
    await click('.helper-answer button[aria-label="前のページ"]:enabled');
    const firstPage=await find('.helper-answer p','確認項目は出発駅と乗車時刻です');
    if (firstPage.getBoundingClientRect().top<answer.getBoundingClientRect().bottom-1 || helperDetail.scrollWidth>helperDetail.clientWidth+1) throw new Error('Hidden first line of helper response');
    await click('.helper-reader button[aria-label="閉じる"]');
    await waitFor(()=>!helperDetail.isConnected && document.activeElement===helperOpen);
    localStorage.setItem('smoke-helper-history',sourceName);
    await window.smokeBot.detach();
    await waitFor(()=>!localStorage.getItem('smoke-helper-history'),20_000);
    await find('.agents .composer');
    await waitFor(()=>document.querySelector<HTMLTextAreaElement>(question)?.value==='準備を別のタスクに依頼');
    await click('.composer button.primary:enabled', '質問を送信');
    await find('.tool-review .review-heading', 'タスクを依頼');
    const route=await find('.tool-review .worker-destination', '提案モデル');
    await find('.tool-review .worker-destination bdi','test / worker · 中');
    if (route.scrollWidth>route.clientWidth+1 || !route.clientHeight) throw new Error('Hidden worker model');
    await find('.tool-review pre', '持ち物を整理');
    if (document.querySelector('.worker-activity')) throw new Error('Dispatched before approval');
    await click('.tool-review button.primary', 'タスクを依頼');
    await find('.tool-review .review-heading', 'タスクの結果を待つ');
    await find('.tool-review .review-disclosure','最長 15 秒');
    await click('.tool-review button.primary', '結果を待つ');
    const waiting=await find('.worker-wait', '持ち物を整理');
    if (waiting.scrollWidth>waiting.clientWidth+1 || !waiting.querySelector('[role=timer]') || !waiting.querySelector('button:enabled')) throw new Error('Hidden wait controls');
    await click('.worker-wait button:enabled','待機だけ終了');
    await find('.chat article[data-role=assistant]', '引き続き持ち物を整理しています');
    if (document.querySelector('.helper-row .related-state time')?.getAttribute('datetime')!==finished ||
      !document.querySelector('.helper-activity')?.previousElementSibling?.textContent?.includes('点検は続いています')) throw new Error('Moved helper');
    if (document.querySelector('.worker-wait')) throw new Error('Stale countdown');
    await type(question,'日帰りと伝えて、あとで天気も確認');
    await click('.composer button.primary:enabled','質問を送信');
    await find('.tool-review .review-heading','実行中のタスクに今伝える');
    await find('.tool-review .worker-destination bdi','test / worker · 中');
    await find('.tool-review pre','日帰りです');
    await click('.tool-review button.primary','今伝える');
    await find('.tool-review .review-heading','次の依頼として追加');
    await find('.tool-review .worker-destination bdi','test / test');
    await find('.tool-review pre','当日の天気を確認');
    await click('.tool-review button.primary','送信待ちに追加');
    await find('.chat article[data-role=assistant]','天気の確認は送信待ちです');
    await click('.worker-activity > div button:enabled','受信箱');
    await click('.panel-task-summary','持ち物を整理');
    const queued=await find('.queued-requests','送信待ち · 1 件');
    await find('.queued-requests li p','当日の天気を確認');
    await find('.queued-requests li small','test / test');
    if (!queued.clientHeight || queued.scrollWidth>queued.clientWidth+1) throw new Error('Clipped pending request');
    await click('.queued-requests li > button:enabled','送信を取り消す');
    await click('.queued-requests dialog[open] button','キャンセル');
    await click('.queued-requests li > button:enabled','送信を取り消す');
    await click('.queued-requests dialog[open] button','送信を取り消す');
    await waitFor(()=>!document.querySelector('.queued-requests'));
    await find('.agent-task','必要なものは筆記用具です');
    await click('button[aria-label="戻る"]');
    await find('.worker-activity .task-badge[data-status=completed]', '報告');
    await type(question,'ヘルパーを含めて一覧を確認');
    await click('.composer button.primary:enabled','質問を送信');
    const listing=await find('.tool-review','ヘルパーを含むタスク一覧を共有');
    await find('.tool-review .worker-outcome','ヘルパー');
    await find('.tool-review .worker-line','旅程の点検');
    await find('.tool-review .worker-line','持ち物を整理');
    if (listing.innerText.includes('乗車時刻') || listing.innerText.includes('南口') || listing.scrollWidth>listing.clientWidth+1) throw new Error('Invalid helper list');
    await click('.tool-review button.primary','今回だけ共有');
    await find('.chat article[data-role=assistant]','依頼の一覧を確認しました');
    await type(question,'筆記用具のタスクを探して出張準備に改名し完了にして');
    await click('.composer button.primary:enabled','質問を送信');
    const search=await find('.tool-review','タスクの検索結果をモデルに共有');
    await find('.worker-query','筆記用具');
    await find('.tool-review .worker-line','持ち物を整理');
    if (search.innerText.includes('必要なものは') || search.scrollWidth>search.clientWidth+1) throw new Error('Invalid task review');
    await click('.tool-review button.primary','今回だけ共有');
    await find('.worker-rename','持ち物を整理');
    await find('.worker-rename','出張準備');
    await click('.tool-review button.primary','会話名を変更');
    await find('.tool-review .worker-line','出張準備');
    await click('.tool-review button.primary','タスクを完了にする');
    await find('.chat article[data-role=assistant]','出張準備を完了にしました');
    await find('.worker-activity .worker-outcome','完了');
    await click('.worker-activity > button:enabled', '出張準備');
    await find('.chat article[data-role=user]', '日帰りです');
    await find('.chat article[data-role=assistant]', '必要なものは筆記用具です');
    await find('.worker-status[data-settled=true]');
    await click('button[aria-label="戻る"]');
    await click('.worker-activity > div button:enabled', '受信箱');
    await click('.panel-task-summary','持ち物を整理');
    await find('.panel-task .agent-task[data-unread=false]');
    await find('.agent-task .task-model', '手動依頼 · test / worker · 中');
    await filterInbox('resolved');
    await click('.panel-task-summary','持ち物を整理');
    const resolved=await find('.agent-task .task-resolution[data-resolution=done] select') as HTMLSelectElement;
    resolved.value='';
    resolved.dispatchEvent(new Event('change',{bubbles:true}));
    await find('.agent-tasks .empty','該当するタスクはありません。');
    await filterInbox('all');
    await click('.panel-task-summary','持ち物を整理');
    const restored=await find('.panel-task .agent-task');
    const control=restored.querySelector<HTMLSelectElement>('.task-resolution[data-resolution=open] select')!;
    control.value='dismissed';
    control.dispatchEvent(new Event('change',{bubbles:true}));
    await find('.agent-task[data-unread=false] .task-resolution[data-resolution=dismissed]');
    await openBot();
    await exerciseInboxItems();
    await type(question,'保存中の下書き');
    const composer=await find('.agents .composer');
    let sawBusy=false,enabledWhileBusy=false;
    const observe=new MutationObserver(()=>{
      if (!composer.querySelector('.chat-model-popup[aria-busy=true]')) return;
      sawBusy=true;
      if (composer.querySelector('.composer-send:enabled')) enabledWhileBusy=true;
    });
    observe.observe(composer,{attributes:true,subtree:true});
    try {
      await chooseModel(chatModel,'fixture','fixture / reasoning','高');
      await find(chatModel,'高');
      await find('.agents .composer .composer-send:enabled');
      if (!sawBusy || enabledWhileBusy || (await find(question) as HTMLTextAreaElement).value!=='保存中の下書き') throw Error('Model change did not protect the draft');
    } finally { observe.disconnect(); }
    await type(question,'');
  }

  async function exerciseInboxItems() {
    await find('.agents .composer');
    await type(question,'受信箱に旅程の確認を追加');
    await click('.composer button.primary:enabled','質問を送信');
    for (const title of ['何時の列車にしますか？','切符を用意','旅程を確認','時刻表を参照']) {
      await find('.tool-review .review-heading','受信箱に追加');
      await find('.tool-review .review-content',title);
      if (title==='何時の列車にしますか？') {
        const early=await find('.review-choices li','8時');
        const late=await find('.review-choices li','9時');
        if (late.offsetTop<=early.offsetTop || !late.innerText.includes('おすすめ') || late.scrollWidth>late.clientWidth+1) throw new Error('Unclear options');
      }
      await click('.tool-review button.primary','受信箱に追加');
    }
    await find('.chat article[data-role=assistant]','旅程の確認を追加しました');
    await find('.agent-sidebar-row [aria-current=true] .agent-count','4');
    await click('.agent-heading .agent-section','受信箱');
    await find('.inbox-item h3','何時の列車にしますか？');
    await click('.inbox-item[aria-label="時刻表を参照"] button','採用する');
    await find('.agent-sidebar-row [aria-current=true] .agent-count','3');
    await click('.item-choices button','おすすめ');
    const answer=await find('.inbox-item textarea') as HTMLTextAreaElement;
    await waitFor(()=>answer.value==='9時');
    const enter=(options:KeyboardEventInit)=>answer.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true,...options}));
    if (!enter({isComposing:true}) || !enter({shiftKey:true})) throw new Error('Unexpected answer during composition');
    const rows=document.querySelectorAll<HTMLElement>('.inbox-item');
    if (rows.length!==3 || [...rows].some(row=>!row.clientHeight || row.scrollWidth>row.clientWidth+1)) throw new Error('Clipped inbox controls');
    await filterInbox('unread');
    await waitFor(()=>document.querySelector<HTMLTextAreaElement>('.inbox-item textarea')?.value==='9時');
    await type('.inbox-item textarea','9時に出発');
    (await find('.inbox-item textarea')).dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}));
    await find('.agent-sidebar-row [aria-current=true] .agent-count','2');
    await click('.inbox-item button','見送る');
    await find('.agent-sidebar-row [aria-current=true] .agent-count','1');
    await click('.inbox-item button','確認しました');
    await find('.agent-tasks .empty','未読はありません');
    await filterInbox('resolved');
    await find('.inbox-item .item-answer','9時に出発');
    await openBot();
    await click('.dock-toggle[aria-expanded=false]');
    await click('#agent-panel-events');
    await find('.event-line','何時の列車にしますか？');
    await find('.event-line','確認待ち');
    await find('.agents .composer');
    await type(question,'採用の通知を閉じて列車の回答だけを渡して');
    await click('.composer button.primary:enabled','質問を送信');
    await find('.tool-review .review-heading','受信箱の内容をモデルに共有');
    await find('.tool-review pre','9時に出発');
    await find('.review-signal pre','採用済み');
    await click('.tool-review button.primary','今回だけ共有');
    await find('.tool-review .review-heading','イベントを閉じる');
    await find('.tool-review pre','時刻表を参照');
    await find('.review-signal pre','採用済み');
    await click('.tool-review button.danger','イベントを閉じる');
    await find('.tool-review .review-heading','タスクを依頼');
    const review=await find('.tool-review','今回だけ添付するイベント（1 件）');
    await find('.review-signal pre','9時に出発');
    if (review.innerText.includes('時刻表を参照') || review.scrollWidth>review.clientWidth+1) throw new Error('Unexpected attached event');
    await click('.tool-review button.primary','タスクを依頼');
    await find('.chat article[data-role=assistant]','列車の回答を確認しました');
    await click('#agent-panel-events');
    await waitFor(()=>[...document.querySelectorAll('.event-line')].filter(row=>row.textContent?.includes('受信箱への回答') && row.textContent.includes('対応済み')).length===2);
    await click('.agent-heading .agent-section','受信箱');
    await find('.agent-tasks .agent-filters [aria-pressed=true]','すべて');
    await click('.panel-task-summary','列車は9時発です');
    const report=await find('.agent-task[data-unread=true][data-notice=report]','列車は9時発です');
    const markRead=[...report.querySelectorAll('button')].find(button=>button.innerText.includes('既読にする'));
    if (!markRead || markRead.disabled) throw new Error('Missing train report read control');
    markRead.click();
    await find('.agent-task[data-unread=false]','列車は9時発です');
    await openBot();
    await find('.agents .composer');
  }
}
