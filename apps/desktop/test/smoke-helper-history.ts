export async function exerciseHelperHistory(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  sourceName:string,
) {
  await find('.thread-bar .thread-title');
  if (document.querySelector('.thread-bar .history-trigger,.thread-picker')) throw new Error('Unexpected Bot chat picker');
  const group=await find('.chat .helper-activity','ヘルパーへの依頼');
  group.querySelector<HTMLElement>('.related-toggle[aria-expanded=false]')?.click();
  const helper=await find('.chat .helper-open','旅程の点検');
  await find('.chat .helper-activity .related-state','完了');
  if (helper.scrollWidth>helper.clientWidth+1 || !helper.clientHeight) throw new Error('Clipped helper in Home');
  helper.click();
  const reader=await find('.helper-reader[open]','確認項目は出発駅と乗車時刻です');
  if (!reader.matches(':modal') || reader.querySelector('.helper-back bdi')?.textContent!==sourceName) throw new Error('Lost requesting chat');
  reader.dispatchEvent(new Event('cancel',{cancelable:true}));
  await waitFor(()=>!reader.isConnected && document.activeElement===helper);
  helper.click();
  (await find('.helper-reader[open] .helper-back',sourceName)).click();
  await waitFor(()=>!document.querySelector('.helper-reader') && document.activeElement===helper);
  await find('.composer');
}
