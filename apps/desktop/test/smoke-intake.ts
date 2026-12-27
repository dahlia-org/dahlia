export async function exercisePackageIntake(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  stage:"prepare"|"exported"|"imported",
) {
  const dialog='.intake-sources .editor-dialog[open]';
  const close=()=>waitFor(()=>!document.querySelector(dialog));
  const click=async(selector:string,label?:string)=>(await find(selector,label)).click();
  const model=async()=>{
    const popup='.chat-model-popup:popover-open';
    await click(`${dialog} .bot-model .chat-model:enabled`);
    await click(`${popup} .account-option[aria-label="fixture"]`);
    await click(`${popup} .model-option[aria-description="fixture / reasoning"]`);
    await click(`${popup} .chat-reasoning button`,'自動');
    await waitFor(()=>!document.querySelector(popup));
  };
  const source='.intake-sources > .intake-source';
  if (stage==='prepare') {
    await click('.intake-heading button','取り込み元を追加');
    await type('.intake-filters input[placeholder="example.com"]','example.org');
    await type('.intake-filters input[placeholder="name@example.com"]','private@example.net');
    await model();
    await click(`${dialog} .primary:enabled`,'停止中で保存');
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
    if (first) await model();
    await click(`${dialog} .primary:enabled`,'停止状態で割り当てる');
    await close();
    await find(`${connector} button`,'割り当てを解除');
    await find(source,'停止中');
    await find(`${source} button`,'再開');
    await click(`${source} button`,'編集');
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
) {
  async function click(selector:string,text?:string) {
    const element=await find(selector,text);
    if (element.matches(":disabled")) throw new Error(`Disabled intake action: ${selector}`);
    element.click();
  }
  const editor='.intake-sources .editor-dialog[open]';
  const source='.intake-source';
  const consent='.intake-consent input';
  const retention='.intake-retention input';
  const close=()=>waitFor(()=>!document.querySelector(editor));
  const popup='.chat-model-popup:popover-open';
  const closePopup=async()=>{
    (await find(popup)).dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));
    await waitFor(()=>!document.querySelector(popup));
  };
  await click('.agent-heading .agent-settings');
  await click('.schedule-link:enabled');
  await click('.intake-heading button','取り込み元を追加');
  if (!withModel) {
    await find('.intake-setup button','コネクタを開く');
    await click(`${editor} .editor-dialog-actions button`,'キャンセル');
    await close();
    return;
  }
  const service=await find(`${editor} .editor-fields > label select`) as HTMLSelectElement;
  if (service.selectedOptions[0]?.textContent?.includes('gmail')!==true) throw new Error('Mail was not first');
  await find('.intake-sharing','fixture / reasoning · 低');
  await find(`${consent}:enabled:not(:checked)`);
  await find(`${editor} .primary:enabled`,'停止中で保存');
  service.value='1';
  service.dispatchEvent(new Event('change',{bubbles:true}));
  const scope=await find('.intake-filters select') as HTMLSelectElement;
  scope.value='all';
  scope.dispatchEvent(new Event('change',{bubbles:true}));
  const warning=await find(`${editor} .editor-fields > [role=alert]`);
  if (!warning.innerText.includes('対象チャンネル') || warning.clientHeight<12 || warning.scrollHeight>warning.clientHeight+1) {
    throw new Error(`Hidden scope warning: ${warning.innerText} ${warning.clientWidth} × ${warning.clientHeight} / ${warning.scrollHeight}`);
  }
  service.value='0';
  service.dispatchEvent(new Event('change',{bubbles:true}));
  await find('.intake-filters input:checked');
  await type('.intake-filters input[placeholder="example.com"]','@Example.ORG');
  await click('.intake-preview summary');
  await find('.intake-preview p','sender domain is example.org');
  const picker=`${editor} .bot-model .chat-model`;
  await click(`${picker}:enabled`);
  await click(`${popup} .account-option[aria-label="fixture"]`);
  await click(`${popup} .model-option[aria-description="fixture / reasoning"]`);
  await find(`${popup} .chat-reasoning button[aria-pressed=true]`,'低');
  await closePopup();
  await find('.intake-sharing','fixture / reasoning · 低');
  await click(`${consent}:enabled:not(:checked)`);
  await click(picker);
  await click(`${popup} .chat-reasoning button`,'高');
  await waitFor(()=>!document.querySelector(popup));
  await find(picker,'高');
  await find(`${consent}:not(:checked)`);
  const fields=await find(`${editor} .editor-fields`);
  if (fields.scrollWidth>fields.clientWidth+1) throw new Error('Intake editor overflow');
  await click(`${editor} .primary:enabled`,'停止中で保存');
  await close();
  await find(source,'停止中');
  await click('.intake-default','fixture / reasoning · 低');
  const defaults='.editor-dialog[open] .automation-model[data-kind="intake"]';
  await waitFor(()=>!!document.activeElement?.matches(`${defaults} .chat-model`));
  await click(`${defaults} .chat-model`);
  await click(`${popup} .account-option[aria-label="test"]`);
  await click(`${popup} .model-option[aria-description="test / test"]`);
  await waitFor(()=>!document.querySelector(popup));
  await click('.editor-dialog[open] .primary:enabled','Bot を保存');
  await waitFor(()=>!document.querySelector('.editor-dialog[open]'));
  await find('.intake-default','test / test');
  await find(source,'fixture / reasoning · 高');
  await find(source,'停止中');
  await click(`${source} button`,'再開');
  await find('.intake-sharing','fixture / reasoning · 高');
  await click(`${consent}:enabled:not(:checked)`);
  await click(`${retention}:not(:checked)`);
  await click(`${consent}:enabled:not(:checked)`);
  await click(`${editor} .primary:enabled`,'保存して有効にする');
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
  await click('.schedule-link:enabled');
  await click(`${source} > .actions > button`,'取り込み元を削除');
  await click(`${source} dialog[open] button`,'取り込み元を削除');
  await waitFor(()=>!document.querySelector(source));
}
