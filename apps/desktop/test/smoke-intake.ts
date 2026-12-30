export async function exercisePackageIntake(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  stage:"prepare"|"exported"|"imported",
) {
  const dialog='.editor-dialog[open]';
  const close=()=>waitFor(()=>!document.querySelector(dialog));
  const click=async(selector:string,label?:string)=>(await find(selector,label)).click();
  const source='.intake-sources > .intake-source';
  if (stage==='prepare') {
    await click('.agent-task-toolbar button','オートメーションを作成');
    await click('.automation-trigger');
    await click('.automation-menu:popover-open button[value=gmail]');
    await click('.intake-filters summary');
    await type('.intake-filters input[placeholder="example.com"]','example.org');
    await type('.intake-filters input[placeholder="name@example.com"]','private@example.net');
    await click(`${dialog} .editor-dialog-actions button:enabled`,'停止中で保存');
    await close();
    await find(source,'停止中');
    return;
  }
  if (stage==='exported') {
    await click(`${source} > .actions > button`,'取り込み元を削除');
    await click(`${source} dialog[open] button`,'取り込み元を削除');
    await waitFor(()=>!document.querySelector(source));
    return;
  }
  const connector='.intake-connector';
  await find(connector,'接続未割り当て');
  if (document.querySelector(source)) throw new Error('Package assigned automatically');
  for (const first of [true,false]) {
    await click(`${connector} button:enabled`,'接続を割り当て');
    const select=await find(`${dialog} select`) as HTMLSelectElement;
    if (select.value || select.options.length!==2 || !select.options[1].textContent?.includes('gmail')) throw new Error('Wrong connection choices');
    select.value='0';
    select.dispatchEvent(new Event('change',{bubbles:true}));
    await click(`${dialog} .primary:enabled`,'停止状態で割り当てる');
    await close();
    await find(`${connector} button`,'割り当てを解除');
    await find(source,'停止中');
    await find(`${source} button`,'再開');
    await click(`${source} button`,'編集');
    await click('.intake-filters > summary');
    const senders=await find('.intake-filters input[placeholder="name@example.com"]') as HTMLInputElement;
    const domains=await find('.intake-filters input[placeholder="example.com"]') as HTMLInputElement;
    if (senders.value || domains.value!=='example.org' || document.querySelector('.intake-sharing input:checked')) throw new Error('Wrong exported intake rules');
    await click(`${dialog} .editor-dialog-actions button`,'キャンセル');
    await close();
    if (!first) break;
    await click(`${connector} > .actions > button`,'割り当てを解除');
    await click(`${connector} dialog[open] button`,'割り当てを解除');
    await find(source,'接続が未割り当て');
    if ((await find(source)).innerText.includes('再開')) throw new Error('Detached source can resume');
  }
  await click('.intake-retired summary');
  const retired=await find('.intake-retired .intake-source','接続変更前の履歴');
  if (retired.innerText.includes('再開') || retired.scrollWidth>retired.clientWidth+1) throw new Error('Invalid replaced source card');
}

export async function exerciseIntake(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  withModel:boolean,
  slide:(index:number,label:string)=>Promise<void>,
) {
  async function click(selector:string,text?:string) {
    const element=await find(selector,text);
    if (element.matches(":disabled")) throw new Error(`Disabled intake action: ${selector}`);
    element.click();
  }
  const editor='.editor-dialog[open]:has(.external-automation)';
  const source='.intake-source';
  const retention='.intake-retention input';
  const close=()=>waitFor(()=>!document.querySelector(editor));
  const popup='.chat-model-popup:popover-open';
  await click('.agent-heading .agent-settings');
  await click('[data-detail=schedules]:enabled');
  await click('.agent-task-toolbar button','オートメーションを作成');
  await click('.automation-trigger');
  await click('.automation-menu:popover-open button[value=gmail]');
  if (!withModel) {
    await find('.intake-setup button','コネクタを開く');
    await click(`${editor} .editor-dialog-actions button`,'キャンセル');
    await close();
    return;
  }
  await find('.automation-trigger','Gmail');
  await find('.intake-sharing','fixture / reasoning · 低');
  if (document.querySelector(`${editor} .trigger-target select:not([aria-label=Bot])`)) throw Error('Redundant Gmail picker');
  if (document.querySelector('.intake-sharing input')) throw Error('Unexpected sharing checkbox');
  await find(`${editor} .primary:enabled`,'保存して有効にする');
  await click('.automation-trigger');
  await click('.automation-menu:popover-open button[value=slack]');
  await find('.intake-sharing','fixture / reasoning · 低');
  if (document.querySelector(`${editor} .trigger-target select:not([aria-label=Bot])`)) throw Error('Redundant Slack picker');
  const scope=await find('.slack-event') as HTMLSelectElement;
  scope.value='all';
  scope.dispatchEvent(new Event('change',{bubbles:true}));
  const warning=await find(`${editor} .external-automation > [role=alert]`);
  if (!warning.innerText.includes('対象チャンネル') || warning.clientHeight<12 || warning.scrollHeight>warning.clientHeight+1) {
    throw new Error(`Hidden scope warning: ${warning.innerText} ${warning.clientWidth} × ${warning.clientHeight} / ${warning.scrollHeight}`);
  }
  await click('.automation-trigger');
  await click('.automation-menu:popover-open button[value=gmail]');
  await click('.trigger-conditions button','条件を追加');
  await type('.trigger-condition input','example.org');
  await find('.trigger-conditions','対応は Bot が判断します');
  if (document.querySelector('.external-automation > textarea, .trigger-tabs')) throw Error('Unexpected follow-up instructions');
  await click('.intake-filters summary');
  await find('.trigger-conditions input:checked');
  await type('.intake-filters input[placeholder="example.com"]','@Example.ORG');
  await click('.intake-preview summary');
  await find('.intake-preview p','sender domain is example.org');
  if (document.querySelector(`${editor} .bot-model`)) throw new Error('Unexpected per-source model');
  await find('.intake-sharing','fixture / reasoning · 低');
  const fields=await find(`${editor} .editor-fields`);
  if (fields.scrollWidth>fields.clientWidth+1) throw new Error('Intake editor overflow');
  async function mode(label:string) {
    const tab=await find('.intake-mode [role=tab]',label);
    tab.dispatchEvent(new MouseEvent('mousedown',{bubbles:true}));
    await waitFor(()=>tab.getAttribute('aria-selected')==='true');
  }
  await mode('自由記述');
  const generated=(await find('.intake-prompt textarea') as HTMLTextAreaElement).value;
  if (!['To','Cc','example.org','送信者','サブドメイン'].every(value=>generated.includes(value)) || generated.includes('event_record')) throw Error('Missing mail filters or leaked system instructions');
  await type('.intake-prompt textarea','');
  await find(`${editor} .primary:disabled`);
  await type('.intake-prompt textarea','契約更新の依頼だけ');
  const prompt=await find('.intake-preview p','契約更新の依頼だけ');
  if (/example.org|explicitly addressed/.test(prompt.innerText)) throw Error('Inactive mail filters in prompt');
  await mode('条件指定');
  await find('.intake-preview p','sender domain is example.org');
  const botPicker='.trigger-target select[aria-label=Bot]';
  const bot=(await find(botPicker) as HTMLSelectElement).value;
  for (const value of ["",bot]) {
    const select=await find(botPicker) as HTMLSelectElement;
    select.value=value;
    select.dispatchEvent(new Event("change",{bubbles:true}));
    await waitFor(()=>(document.querySelector(botPicker) as HTMLSelectElement)?.value===value);
  }
  await find('.intake-sharing','fixture / reasoning · 低');
  await mode('自由記述');
  if ((await find('.intake-prompt textarea') as HTMLTextAreaElement).value!=='契約更新の依頼だけ') throw Error('Lost prompt');
  await mode('条件指定');
  await type('.trigger-condition input','new.example.org');
  await mode('自由記述');
  if (!(await find('.intake-prompt textarea') as HTMLTextAreaElement).value.includes('new.example.org')) throw Error('Stale generated criteria');
  await mode('条件指定');
  await mode('自由記述');
  await click('.intake-prompt button','前の自由記述に戻す');
  await waitFor(()=>(document.querySelector('.intake-prompt textarea') as HTMLTextAreaElement).value==='契約更新の依頼だけ');
  await mode('条件指定');
  await type('.trigger-condition input','example.org');
  await click(`${editor} .editor-dialog-actions button:enabled`,'停止中で保存');
  await close();
  await find(source,'停止中');
  await click('.intake-default','fixture / reasoning · 低');
  const defaults='.settings-dialog [data-setting="agents.intakeModel"]';
  await click(`${defaults} .chat-model`);
  await slide(2,'高');
  await waitFor(()=>!document.querySelector(popup));
  await find(defaults,'高');
  await click('.settings-dialog .session button:enabled','閉じる');
  await find('.intake-default','fixture / reasoning · 高');
  await find(source,'停止中');
  await click(`${source} button`,'再開');
  await find('.intake-sharing','fixture / reasoning · 高');
  await click('.intake-filters > summary');
  await click(`${retention}:not(:checked)`);
  await click(`${editor} .primary:enabled`,'再開');
  await close();
  await find(source,'確認 1 件、追加 1 件');
  await find(source,'ツールの詳細を保存中');
  await click(`${source} button[aria-label="取り込みのスレッド"]`);
  await click('.intake-run > summary','取り込み完了');
  await click('.intake-run .intake-preview summary');
  await find('.intake-run p','sender domain is example.org');
  await find('.intake-run p','1件の提案を記録しました');
  await find('.intake-tools','ツール実行 · 2 件');
  await find('.intake-tools li','mcp__gmail__list_messages');
  if (document.querySelector('.intake-tool-details')) throw new Error('Tool details opened before selection');
  await click('.intake-tools li button','event_record');
  await find('.intake-tool-details pre','alex@example.org');
  const log=await find('.intake-log .editor-fields');
  if (log.scrollWidth>log.clientWidth+1) throw new Error('Intake history overflows');
  await click('.intake-tools-header > button','詳細を削除');
  await click('.intake-tools dialog[open] button','キャンセル');
  await find('.intake-tool-details pre','alex@example.org');
  await click('.intake-tools-header > button','詳細を削除');
  await click('.intake-tools dialog[open] button','詳細を削除');
  await find('.intake-tools','名前と成否のみ');
  await find('.intake-tool-summary','event_record');
  if (log.innerText.includes('alex@example.org') || document.querySelector('.intake-tools li button')) throw new Error('Deleted details still accessible');
  await click('.intake-log button[aria-label="閉じる"]');
  await close();
  await click(`${source} button`,'今すぐ実行');
  await find(source,'確認 1 件、追加 0 件');
  await click(`${source} button`,'一時停止');
  await find(source,'停止中');
  if (document.querySelector('.intake-retaining')) throw new Error('Paused source still retains details');
  await click('#agent-panel-events');
  await click('.event-entry[data-incoming=true] .event-line','日程案への返信が必要です');
  await find('.event-detail .agent-task[data-unread=true]','日程案への返信が必要です');
  await click('.event-detail button','元のメッセージを開く');
  await click('.event-detail button:enabled','見送る');
  await find('.event-detail .agent-task[data-unread=false]','見送り済み');
  await click('.agent-heading .agent-settings');
  await click('[data-detail=schedules]:enabled');
  await click(`${source} > .actions > button`,'取り込み元を削除');
  await click(`${source} dialog[open] button`,'取り込み元を削除');
  await waitFor(()=>!document.querySelector(source));
}
