export async function exerciseHelperHistory(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  sourceName:string,
) {
  const click=async (selector:string,text?:string)=>(await find(selector,text)).click();
  await click('.thread-bar button[aria-label="新しい会話"]:enabled');
  await find('.agent-welcome','記録係');
  await click('.thread-bar .history-trigger:enabled');
  const picker=await find('.thread-picker[open]');
  const toggle=await find('.thread-picker .helper-branch .related-toggle[aria-expanded=false]');
  const branch=toggle.closest('.helper-branch')!;
  const parent=branch.previousElementSibling;
  if (!parent?.matches('.thread-option[data-current=false]') || !parent.textContent?.includes(sourceName) ||
      document.querySelector('aside .helper-branch,.thread-picker .helper-open')) throw new Error('Orphan or eagerly opened helper');
  toggle.click();
  const helper=await find('.thread-picker .helper-open','旅程の点検');
  await find('.thread-picker .related-state','完了');
  if (branch.scrollWidth>branch.clientWidth+1 || helper.scrollWidth>helper.clientWidth+1 || !helper.clientHeight) throw new Error('Clipped helper in history');
  toggle.focus();
  toggle.dispatchEvent(new KeyboardEvent('keydown',{key:'ArrowDown',bubbles:true,cancelable:true}));
  if (document.activeElement!==helper) throw new Error('Cannot reach helper from history');
  helper.click();
  const reader=await find('.helper-reader[open]','確認項目は出発駅と乗車時刻です');
  if (!picker.matches(':modal') || reader.querySelector('.helper-back bdi')?.textContent!==sourceName) throw new Error('Lost requesting chat in history');
  reader.dispatchEvent(new Event('cancel',{cancelable:true}));
  await waitFor(()=>!reader.isConnected && picker.matches(':modal') && document.activeElement===helper);
  await type('.thread-picker input','旅程の点検');
  await find('.thread-picker [role=status]','一致する会話はありません');
  if (picker.querySelector('.helper-branch')) throw new Error('Helper in search results');
  await type('.thread-picker input','');
  await click('.thread-picker .helper-branch .related-toggle[aria-expanded=false]');
  await click('.thread-picker .helper-open','旅程の点検');
  await click('.helper-reader[open] .helper-back',sourceName);
  await waitFor(()=>!picker.isConnected && !document.querySelector('.helper-reader'));
  await find('.chat .history-trigger bdi',sourceName);
  await find('.chat .helper-open','旅程の点検');
}
