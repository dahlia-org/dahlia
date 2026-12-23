export async function exerciseAgentViews(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  agentPage:()=>HTMLElement|null|undefined,
) {
  const click=async (selector:string,text?:string)=>(await find(selector,text)).click();
  const key=(target:HTMLElement,key:string)=>target.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));
  const list='.agent-list:popover-open';
  const trace=(window as Window & {smokeTrace?:(input:{step:string;openAgentLink:true})=>Promise<void>}).smokeTrace!;
  const openCopiedLink=()=>trace({step:'Open copied Agent link',openAgentLink:true});
  const add='dialog[open][aria-label="ビューを追加"]';
  const edit='dialog[open][aria-label="ビューを編集"]';
  async function checkList() {
    await find('.agent-document');
    await waitFor(()=>!!agentPage()?.textContent?.includes('Static list'));
    if (document.querySelectorAll('.agent-heading').length!==1) throw new Error('Duplicate agent heading');
    if (agentPage()?.querySelector('script,form,img,[onclick],[href]')) throw new Error('Active agent view content');
  }
  await click('.agent-crumb');
  await click(`${list} button`,'ホームとビュー');
  await click('.view-library button:enabled','ビューを追加');
  await waitFor(()=>!!document.activeElement?.matches(`${add} input[name=ja]`));
  await type(`${add} input[name=ja]`,'一覧');
  await type(`${add} input[name=path]`,'views/index.html');
  await click(`${add} button:enabled`,'ビューを保存');
  await checkList();
  await click('.view-document-tools button[aria-label="ビューを編集"]');
  await click(`${edit} .editor-remove`);
  await find('dialog[open]','ホームのファイルは残ります');
  await click('dialog[open] button','キャンセル');
  await click(`${edit} button`,'キャンセル');
  await waitFor(()=>!document.querySelector('dialog[open]'));
  await click('.agent-crumb');
  await click(`${list} > button`,'記録係');
  const chat=await find('.agent-crumb','記録係');
  await find('.chat');
  key(chat,'ArrowDown');
  const first=await find(`${list} > button`,'チャット');
  await waitFor(()=>document.activeElement===first);
  key(first,'Escape');
  await waitFor(()=>document.activeElement===chat && !document.querySelector(list) && chat.getAttribute('aria-expanded')==='false');
  localStorage.removeItem('smoke-agent');
  localStorage.removeItem('smoke-agent-count');
  await click('.agent-crumb');
  await click(`${list} button`,'ホームとビュー');
  await click('.view-library .view-row button[aria-description="別ウィンドウで開く"]');
  await click('.agent-crumb');
  await click(`${list} button`,'記録係');
  await find('.agents .chat');
  await waitFor(()=>localStorage.getItem('smoke-agent')==='ready');
  await openCopiedLink();
  if (!chat.isConnected || !document.querySelector('.chat')) throw new Error('Detached view replaced the chat');
  await click('.agent-crumb');
  await click(`${list} button`,'ホームとビュー');
  await click('.view-library .view-select','一覧');
  await checkList();
  await click('.window-navigation button[aria-label="戻る"]:enabled');
  await find('.view-library');
  await click('.window-navigation button[aria-label="進む"]:enabled');
  await checkList();
  await click('.agent-document nav button','[1] Next');
  await waitFor(()=>document.querySelector('.agent-document small')?.textContent==='views/next.md');
  await find('.agent-document h1','Details');
  await click('.agent-document .agent-link');
  await find('.agent-document .agent-link[data-status=copied]');
  await click('.agent-document button','戻る');
  await checkList();
  await click('.agent-crumb');
  await click(`${list} .agent-link`);
  await find(`${list} .agent-link[data-status=copied]`);
  await click(`${list} > button`,'チャット');
  if ((await find('.agent-crumb','チャット')).innerText.trim()!=='チャット') throw new Error('Unexpected chat title');
  await openCopiedLink();
  await find('.agent-crumb','記録係');
  await find('.chat');
  if (localStorage.getItem('smoke-agent-count')!=='1') throw new Error('Duplicate Agent view window');
}
