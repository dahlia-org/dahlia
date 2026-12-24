export async function exerciseChat(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean,timeoutMs?:number)=>Promise<void>,
  withModel:boolean,
  readReply:(choice:HTMLElement,number:number,body?:string)=>Promise<void>,
  closeGatewaySettings:()=>Promise<void>,
) {
  const click = async (selector:string,label?:string)=>(await find(selector,label)).click();
  const history = '.thread-bar .history-trigger:enabled';
  async function openHistory() {
    if (document.querySelector(history)) return click(history);
    await click('.agent-crumb');
    await click('.agent-list:popover-open button:enabled','会話履歴');
  }
  const question = '.composer textarea[aria-label="質問"]';
  const newChat=(modifiers:KeyboardEventInit={})=>window.dispatchEvent(new KeyboardEvent('keydown',{
    key:'N',metaKey:true,shiftKey:true,cancelable:true,...modifiers,
  }));
  async function openReferences() {
    await click('.composer-add:enabled');
    await click('.chat-options:popover-open .reference-trigger:enabled','ミーティングやチャットを参照');
    await find('.reference-picker[open]');
    if (document.querySelector('.chat-options:popover-open')) throw new Error('Reference picker did not dismiss Add');
  }
  const add=await find('.composer-add:enabled');
  add.click();
  const menu=await find('.chat-options:popover-open');
  await waitFor(()=>!!document.activeElement?.matches('.chat-attach'));
  const bounds=menu.getBoundingClientRect();
  if (bounds.left<0 || bounds.right>innerWidth || bounds.top<0 || bounds.bottom>innerHeight || menu.scrollWidth>menu.clientWidth+1) throw new Error('Add menu clipped');
  const navigate=(key:string)=>document.activeElement!.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));
  navigate('ArrowDown');
  await waitFor(()=>!!document.activeElement?.matches('.reference-trigger'));
  navigate('Escape');
  await waitFor(()=>!menu.matches(':popover-open') && document.activeElement===add);
  add.click();
  await click('.chat-options:popover-open .composer-access input[type=checkbox]:enabled');
  add.click();
  await click('.meeting-grant','今回のみ · 全会議');
  await waitFor(()=>!document.querySelector('.meeting-grant') && !!document.activeElement?.matches(question));
  await openReferences();
  await click('.reference-picker .search-scopes button','チャット');
  await find('.reference-results .chat-results button','整理の練習');
  await type('.reference-picker input','検索用 #11。');
  await click('.reference-results .chat-results button','履歴の発言 #11。');
  const excerpt=await find('.reference-review pre','履歴の発言 #11。');
  if (excerpt.innerText.includes('#12。')) throw new Error('Reference includes later turns');
  await click('.reference-review button','参照に追加');
  await click('.reference-chips summary','検索用の会話');
  await find('.reference-chips pre','履歴の発言 #11。');
  await click('.reference-chips button[aria-description="参照を外す"]');
  await waitFor(()=>!document.querySelector('.reference-chips'));
  await openHistory();
  await type('.thread-picker input','見つからない会話');
  await find('.thread-picker [role=status]','一致する会話はありません');
  await type('.thread-picker input','検索用 dahlia');
  await find('.thread-picker h3','保管済み');
  (await find('.thread-picker input')).dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}));
  await find('.chat article','履歴の発言 #82。');
  for (const [label,last,count] of [['古い発言',42,40],['古い発言',2,3],['新しい発言',42,40],['新しい発言',82,40]] as const) {
    await click('.chat-pages button:enabled',label);
    await find('.chat article:last-child',`履歴の発言 #${last}。`);
    if (document.querySelectorAll('.chat article').length!==count) throw new Error('Incorrect page size');
  }
  await click('.chat-pages button:enabled','最新の発言');
  await waitFor(()=>document.querySelectorAll('.chat-pages button').length===2);
  await openHistory();
  await type('.thread-picker input','dahlia #7。');
  await find('.thread-results mark','#7。');
  await click('.thread-results [data-choice]','履歴の発言 #7。');
  await find('.chat article[data-match]','履歴の発言 #7。');
  await click('.chat-pages button:enabled','新しい発言');
  await find('.chat article:last-child','履歴の発言 #47。');
  await click('.window-navigation button[aria-label="検索"]');
  await type('input#search','検索用 #11。');
  await find('.search-scopes button[aria-pressed=true]','チャット');
  await find('.chat-results mark','#11。');
  const searchField = await find('input#search');
  searchField.focus();
  searchField.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}));
  await find('.chat article[data-match]','履歴の発言 #11。');
  await waitFor(()=>!document.querySelector('.search-dialog'));
  const settled='aside .thread-section[data-group=settled]';
  const activeChats='aside .thread-section[data-group=chat]';
  if (withModel) {
    await readReply(await find(`${activeChats} [data-unread] [data-choice]`,'整理の練習 01'),1,'再起動しても元の質問は一つです');
    await find('.chat .session-divider','再起動後に回答を再開しました');
    if (document.querySelectorAll('.chat article').length!==2) throw new Error('Duplicate question or reply after restart');
    await click('.thread-bar [aria-label="対応済みにする"]:enabled');
    await find('.thread-bar [aria-label="チャットに戻す"]:enabled');
  }
  await find(`${settled} h3 .reply-dot`);
  const sidebar=await find('aside nav[aria-busy=false]');
  const heading=await find(`${settled} h3`);
  const toggle=await find(`${settled} h3 [aria-expanded=false]`,'対応済み');
  const arrow=(target:HTMLElement,key:string)=>target.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));
  const anchored=()=>Math.abs(heading.getBoundingClientRect().bottom-sidebar.getBoundingClientRect().bottom)<18;
  sidebar.scrollTop=0;
  await waitFor(anchored);
  sidebar.scrollTop=sidebar.scrollHeight;
  await waitFor(anchored);
  sidebar.scrollTop=Math.floor(sidebar.scrollTop/2);
  const offset=sidebar.scrollTop;
  toggle.focus({preventScroll:true});
  if (arrow(toggle,'ArrowRight')) throw new Error('Settled did not handle ArrowRight');
  await find(`${settled} h3 [aria-expanded=true]`);
  const distance=()=>heading.getBoundingClientRect().top-sidebar.getBoundingClientRect().top;
  try {
    await waitFor(()=>Math.abs(distance())<10);
  } catch (error) {
    throw new Error(`${error}; settled offset: ${distance()}, connected: ${heading.isConnected}, scroll: ${sidebar.scrollTop}/${sidebar.scrollHeight-sidebar.clientHeight}`);
  }
  sidebar.scrollTop=sidebar.scrollHeight;
  await waitFor(()=>heading.getBoundingClientRect().bottom<sidebar.getBoundingClientRect().top);
  heading.scrollIntoView({block:'start'});
  arrow(toggle,'ArrowDown');
  const firstSettled=await find(`${settled} [data-choice]`);
  await waitFor(()=>document.activeElement===firstSettled);
  arrow(firstSettled,'ArrowLeft');
  await waitFor(()=>toggle.ariaExpanded==='false' && document.activeElement===toggle && sidebar.scrollTop===offset && anchored());
  await click(`${settled} h3 [aria-expanded=false]`);
  await click(`${settled} .thread-more`,'さらに 1 件表示');
  await find(`${settled} [data-choice]`,'整理の練習 01');
  const mark=async (label:string,range:boolean)=>(await find(`${settled} [data-choice]`,label)).dispatchEvent(
    new MouseEvent('click',{bubbles:true,metaKey:!range,shiftKey:range}));
  await mark('整理の練習 26',false);
  await find('aside .thread-actions','1 件選択');
  await mark('整理の練習 24',true);
  await find('aside .thread-actions','3 件選択');
  (await find(`${settled} [data-choice]`,'整理の練習 25')).dispatchEvent(new MouseEvent('contextmenu',{bubbles:true,cancelable:true}));
  await click('.thread-menu:popover-open button','チャットに戻す');
  await waitFor(()=>document.querySelectorAll(`${activeChats} [data-choice]`).length===3);
  if (document.querySelector(`${activeChats} .thread-count`)) throw new Error('Redundant count on open chats');
  await find(`${settled} .thread-count`,'23');
  await click(`${activeChats} h3 [aria-expanded=true]`);
  await find(`${activeChats} .thread-count`,'3');
  await find(`${activeChats} h3 .reply-dot`);
  const create=await find(`${activeChats} .thread-create:enabled`);
  create.focus();
  await waitFor(()=>document.activeElement===create && create.tabIndex===0 && create.getBoundingClientRect().width>0);
  if (document.hasFocus()) await waitFor(()=>getComputedStyle(create).opacity==='1' && getComputedStyle(create).pointerEvents==='auto');
  await click(`${activeChats} h3 [aria-expanded=false]`);
  await readReply(await find(`${activeChats} [data-unread] [data-choice]`,'整理の練習 25'),25);
  await find(`${activeChats} [aria-current=true] time[datetime][aria-description]`);
  await click('.thread-bar [aria-label="対応済みにする"]:enabled');
  await find('.thread-bar [aria-label="チャットに戻す"]:enabled');
  await waitFor(()=>document.querySelectorAll(`${activeChats} [data-choice]`).length===2);
  (await find(`${activeChats} [data-choice]`)).dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',metaKey:true,bubbles:true,cancelable:true}));
  await waitFor(()=>document.querySelectorAll(`${activeChats} [data-choice]`).length===1);
  await click(`${activeChats} .thread-place:enabled`);
  await waitFor(()=>!document.querySelector(`${activeChats} [data-choice]`));
  await click(history);
  await click('.thread-results button','中断の復旧確認');
  await find('.chat-failure[data-status=interrupted]','自動で再送はしていません');
  if (document.querySelector('.chat-failure button')) throw new Error('Archived thread can be retried');
  await click('aside .thread-create:enabled');
  const input = await find(`${question}:enabled`) as HTMLTextAreaElement;
  await waitFor(()=>document.activeElement===input);
  const press = (key:string,isComposing=false)=>input.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true,isComposing}));
  await type(question,'/');
  const active = '.chat-commands:popover-open [aria-selected=true]';
  const first = await find(active,'/clear');
  const commandBounds = first.getBoundingClientRect();
  if (!commandBounds.width || commandBounds.top<0 || commandBounds.bottom>innerHeight) throw new Error('Command menu outside the window');
  press('ArrowDown');
  await find(active,'/learn');
  press('Enter',true);
  if (input.value!=='/') throw new Error('Command selected during composition');
  press('Escape');
  await waitFor(()=>!document.querySelector(active));
  await type(question,'/cl');
  await find(active,'/clear');
  press('Tab');
  await find('.fresh-session','これまでの発言は送りません');
  await click('.fresh-session button');
  await waitFor(()=>!document.querySelector('.fresh-session') && input.value==='');
  const canvas=document.createElement('canvas');
  canvas.width=1600;
  canvas.height=800;
  const paint=canvas.getContext('2d')!;
  paint.fillStyle='#6059b3';
  paint.fillRect(0,0,canvas.width,canvas.height);
  const png=await new Promise<Blob>((resolve,reject)=>canvas.toBlob(blob=>blob ? resolve(blob) : reject(new Error('PNG encoding failed'))));
  const attach=async (action:'drop'|'paste'|'choose')=>{
    const transfer=new DataTransfer();
    transfer.items.add(new File([png],'sample.png',{type:'image/png'}));
    if (action==='choose') {
      const file=await find('.composer input[type=file]') as HTMLInputElement;
      file.addEventListener('click',event=>{
        event.preventDefault();
        file.files=transfer.files;
        file.dispatchEvent(new Event('change',{bubbles:true}));
      },{once:true});
      await click('.composer-add:enabled');
      await click('.chat-options:popover-open .chat-attach:enabled','画像を添付');
      if (document.querySelector('.chat-options:popover-open')) throw new Error('Add menu remained after file selection');
    } else {
      const event=new Event(action,{bubbles:true,cancelable:true});
      Object.defineProperty(event,action==='drop' ? 'dataTransfer' : 'clipboardData',{value:transfer});
      (await find(question)).dispatchEvent(event);
    }
    await find('.chat-attachments img');
  };
  const preview=async (selector:string)=>{
    await click(selector);
    const picture=await find('dialog.chat-image-preview[open] img') as HTMLImageElement;
    await waitFor(()=>picture.complete);
    if (!picture.src.startsWith('data:image/jpeg;base64,/9j/') || picture.naturalWidth!==1280 || picture.naturalHeight!==640) throw new Error(`Unexpected image: ${picture.naturalWidth} x ${picture.naturalHeight}`);
    await click('.chat-image-preview button[aria-label="閉じる"]');
    await waitFor(()=>!document.querySelector('.chat-image-preview'));
  };
  await attach('choose');
  await find('aside .thread-directory [data-draft]','未送信');
  await click(`${activeChats} h3 [aria-expanded=true]`);
  await find(`${activeChats} h3 .thread-draft[aria-description]`,'未送信');
  await click(`${activeChats} h3 [aria-expanded=false]`);
  await preview('.chat-attachments button[aria-label="添付画像 1"]');
  const storeValue=Storage.prototype.setItem;
  try {
    Storage.prototype.setItem=function(key,value) {
      if (key.startsWith('chat:') && key.endsWith(':draft') && JSON.parse(value).prompt==='メインからの下書き') throw new DOMException('quota','QuotaExceededError');
      storeValue.call(this,key,value);
    };
    await type(question,'メインからの下書き');
    await find('.chat-disclosure','下書きはアプリ終了まで保持します');
  } finally { Storage.prototype.setItem=storeValue; }
  const approval=(value:string)=>`.approval-trigger[data-approval="${value}"]:enabled`;
  async function changeApproval(from:string,to:string) {
    await click(approval(from));
    const panel=await find('.approval-picker:popover-open','外部への送信や削除');
    await waitFor(()=>panel.querySelector('[aria-pressed=true]')===document.activeElement);
    const bounds=panel.getBoundingClientRect();
    if (!bounds.width || bounds.left<0 || bounds.right>innerWidth || bounds.top<0 || bounds.bottom>innerHeight || panel.scrollWidth>panel.clientWidth) {
      throw new Error(`Approval menu outside the window: ${JSON.stringify(bounds)}`);
    }
    document.activeElement!.dispatchEvent(new KeyboardEvent('keydown',{key:'End',bubbles:true,cancelable:true}));
    await waitFor(()=>panel.querySelector('[data-approval=fullAccess]')===document.activeElement);
    await click(`.approval-picker:popover-open button[data-approval="${to}"]`);
    await find(approval(to));
    await waitFor(()=>!document.querySelector('.approval-picker:popover-open'));
  }
  if (withModel) await changeApproval('autoReview','ask');
  const sibling='送らずに残しておく質問';
  const drafts='aside .thread-directory [data-draft]';
  await find('aside .thread-create:enabled');
  if (!newChat({isComposing:true}) || !newChat({repeat:true}) || !newChat({altKey:true}) || !newChat({ctrlKey:true})) {
    throw new Error('Consumed a modified or composing new chat shortcut');
  }
  if (newChat()) throw new Error('New chat shortcut was ignored');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>(`${question}:enabled`)?.value==='');
  const blank=await find(`${question}:enabled`);
  await waitFor(()=>document.activeElement===blank);
  (await find('.agent-crumb')).focus();
  newChat();
  await waitFor(()=>document.activeElement===blank && blank.isConnected);
  if (document.querySelector('.chat-attachments img,.chat-disclosure[role=status]')) throw new Error('The new draft inherited temporary materials');
  if (withModel) await find(approval('autoReview'));
  if (document.querySelector('aside .thread-create:enabled')) throw new Error('Can open another blank draft');
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await find('.home');
  await click('.window-navigation button[aria-label="戻る"]:enabled');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>(`${question}:enabled`)?.value==='メインからの下書き');
  await find('.chat-attachments img');
  await click('aside .thread-create:enabled');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>(`${question}:enabled`)?.value==='');
  await type(question,sibling);
  await openReferences();
  await click('.reference-meeting button','要約');
  await find('.reference-review pre','# 要約');
  await click('.reference-review button','参照に追加');
  await find(`${drafts}[aria-current=true]`,sibling);
  await waitFor(()=>document.querySelectorAll(drafts).length===2);
  await click('.window-navigation button[aria-label="戻る"]:enabled');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>(`${question}:enabled`)?.value==='メインからの下書き');
  await find('.chat-attachments img');
  await click('.window-navigation button[aria-label="進む"]:enabled');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>(`${question}:enabled`)?.value===sibling);
  await find('.reference-chips summary','動作確認');
  await openHistory();
  await type('.thread-picker input',sibling);
  await find('.thread-results [role=status]','一致する会話はありません');
  if (document.querySelector('.thread-picker [data-draft]')) throw new Error('Unsent text in search results');
  await type('.thread-picker input','');
  await click('.thread-picker [data-draft]','一時保存の下書き');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>(question)?.value==='メインからの下書き');
  await find('.chat-attachments img');
  if (document.querySelector('.reference-chips')) throw new Error('The original draft inherited sibling references');
  if (withModel) await find(approval('ask'));
  localStorage.removeItem('smoke-chat-window');
  await click('.agent-crumb');
  await click('.agent-list:popover-open button:enabled','別ウィンドウで開く');
  await find('.chat-elsewhere','この会話は別ウィンドウで開いています。');
  await waitFor(()=>localStorage.getItem('smoke-chat-window')==='ready',25_000);
  await closeGatewaySettings();
  await click('.chat-elsewhere button','ウィンドウを表示');
  localStorage.setItem('smoke-chat-window','return');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>(question)?.value==='別窓からの下書き');
  await preview('.chat-attachments button[aria-label="添付画像 1"]');
  await type(question,'');
  await click('.chat-attachments button[aria-label="画像 1 を外す"]:enabled');
  await waitFor(()=>!document.querySelector('.chat-attachments'));
  await waitFor(()=>document.querySelectorAll(drafts).length===1);
  async function clearSibling() {
    await click(drafts,sibling);
    await waitFor(()=>document.querySelector<HTMLTextAreaElement>(`${question}:enabled`)?.value===sibling);
    if (withModel) await find(approval('autoReview'));
    await find('.reference-chips summary','動作確認');
    await type(question,'');
    await click('.reference-chips button[aria-description="参照を外す"]');
    await waitFor(()=>!document.querySelector(drafts));
  }
  if (!withModel) {
    await type(question,"/learn test");
    await find(".composer small","チャットの既定にする");
    await find(".composer .chat-model:enabled");
    await type(question,"");
    return clearSibling();
  }
  async function changeDefaults(model:"reasoning"|"test") {
    const menu=".chat-model-popup:popover-open";
    await click(".composer .chat-model:enabled");
    await click(menu+" .model-option",model==="reasoning" ? "Claude Opus 5.5" : "test");
    if (model==="reasoning") await click(menu+" .chat-reasoning button","低");
    await waitFor(()=>!document.querySelector(menu));
    await click(".composer .chat-model[data-custom=true]:enabled");
    await click(menu+" .chat-default-action:enabled","チャットの既定にする");
    await waitFor(()=>!document.querySelector(menu));
  }
  await find(approval('ask'));
  await changeDefaults('reasoning');
  const current=await find('.composer .chat-model[data-custom=false]:enabled','Claude Opus 5.5');
  const bar=await find('.composer-actions');
  const buttons=Array.from(bar.querySelectorAll<HTMLElement>(':scope > button'));
  if (buttons.length!==4 || !buttons[0]?.matches('.composer-add') || !buttons[1]?.matches('.approval-trigger') || buttons[2]!==current ||
    !buttons[3]?.matches('.composer-send') || bar.scrollWidth>bar.clientWidth+1 || bar.clientHeight>44 ||
    !current.innerText.includes('低') || current.innerText.includes('fixture') || current.closest('[title]') || !current.ariaLabel?.includes('fixture / reasoning') ||
    document.querySelector<HTMLElement>('.chat')?.innerText.includes('質問と会話履歴') || bar.innerText.includes('スキルとツール')) throw new Error('Incorrect composer actions or model name');
  const composer=current.closest("form")!;
  current.focus();
  const idleBorder=getComputedStyle(composer).borderColor;
  const composerField=await find(question);
  composerField.focus();
  if (document.activeElement!==composerField) throw new Error("Composer did not receive initial focus");
  current.click();
  const popup='.chat-model-popup:popover-open';
  const effort=`${popup} .chat-reasoning button`;
  await find(`${effort}[aria-pressed=true]`,'低');
  const list=await find(`${popup} .chat-model-list`);
  const pane=await find(`${popup} .chat-reasoning`,'Claude Opus 5.5');
  if (document.querySelectorAll(effort).length!==3 || pane.getBoundingClientRect().left<list.getBoundingClientRect().right-1 ||
      document.querySelector(`${popup} input[type=range]`)) throw new Error('Expected model list and supported efforts side by side');
  await find(`${popup} .model-default[aria-pressed=true][aria-description="fixture / reasoning · 低"]`,'デフォルト');
  if (!list.contains(document.activeElement)) throw new Error("Opening the model picker should focus the model list");
  if (getComputedStyle(composer).borderColor!==idleBorder) throw new Error("Model picker left the composer highlighted");
  const stars=`${popup} .harness-tabs button[aria-label="お気に入り"]`;
  const firstFavorite=(await find(`${popup} .model-option`)).innerText;
  await click(`${popup} .model-row .model-star`);
  await click(stars);
  await find(`${popup} .model-star[aria-pressed=true]`);
  if (document.querySelectorAll(`${popup} .model-option`).length!==1 ||
      (await find(`${popup} .model-option`)).innerText!==firstFavorite) throw new Error("Favorite filter");
  await click(`${popup} .model-star`);
  await find(`${popup} [role=status]`,"モデルの星");
  await click(`${popup} .harness-tabs button[aria-label="Pi"]`);
  await click(`${popup} .model-filter`);
  await type(`${popup} input[type=search]`,'fixture Opus 5.5');
  const option=await find(`${popup} .model-option`,'Claude Opus 5.5');
  if (option.innerText.includes('fixture') || document.querySelectorAll(`${popup} .model-option`).length!==1) throw new Error('Model search or label');
  navigate('Escape');
  await find(`${popup} .model-default`);
  await click(`${popup} .model-option[aria-description="test / test"]`);
  await find('.chat-model[data-custom=true]','test');
  await waitFor(()=>!document.querySelector(popup) && current.ariaExpanded==="false");
  current.click();
  await find(`${popup} .model-option[aria-pressed=true]`,'test');
  await click(`${popup} .model-option[aria-description="fixture / reasoning"]`,'Claude Opus 5.5');
  await find('.chat-model[data-custom=true]','Claude Opus 5.5');
  await find(`${effort}[aria-pressed=true]`,'自動');
  await find(`${popup} .model-option[aria-pressed=true]`,'Claude Opus 5.5');
  await click(effort,'高');
  await find('.chat-model[data-custom=true]','高');
  await waitFor(()=>!document.querySelector(popup) && document.activeElement===current);
  await type(question,'再送を確認');
  await click('.composer button.primary:enabled','質問を送信');
  const checkDenied=async()=>{
    const alert=await find('.chat-failure','このモデルを使う権限がありません');
    if (!alert.innerText.includes('403') || alert.innerText.includes('Error:')) throw new Error('Missing model permission guidance');
  };
  await checkDenied();
  await find(approval('ask'));
  await find('.chat-model[data-custom=true]','高');
  await clearSibling();
  await click(history);
  await click('.thread-picker [data-choice]','再送を確認');
  await checkDenied();
  await find(approval('ask'));
  await find('.chat-model[data-custom=true]','高');
  await type(`${question}:enabled`,'次の質問の下書き');
  const draft = await find(question) as HTMLTextAreaElement;
  if (draft.value!=='次の質問の下書き') throw new Error(`Draft was not entered: ${draft.value.length}`);
  const retry = await find('.chat-failure button') as HTMLButtonElement;
  if (retry.disabled || !retry.textContent?.includes('再試行')) throw new Error(`Retry unavailable: ${retry.outerHTML} ${document.querySelector('.chat-running')?.textContent}`);
  retry.click();
  await find('.chat article[data-role=assistant]','再送できました');
  const work=await find('.work-log[data-state=answered] .work-toggle[aria-expanded=false][aria-description="操作 1 件"]','で完了');
  if (work.querySelector('.agent-avatar') || document.querySelector('.chat-operation')) throw new Error('Unexpected personal chat heading');
  work.click();
  await click('.chat-operation[data-state=completed] summary','ガイドを参照');
  const operationDetails=await find('.chat-operation[open] .operation-info[tabindex="0"]','トピック：要約');
  if (operationDetails.clientHeight>innerHeight*.36+1 || getComputedStyle(operationDetails).overflowY!=='auto') throw new Error('Unbounded operation details');
  const guide=await find('.chat-operation[open] .operation-excerpt','How a summary is made');
  if (!guide.innerText.endsWith('…') || guide.scrollWidth>guide.clientWidth+1) throw new Error('Invalid guide preview');
  work.click();
  await waitFor(()=>!document.querySelector('.chat-operation'));
  await changeApproval('ask','fullAccess');
  await changeApproval('fullAccess','ask');
  const count = document.querySelectorAll('.chat article[data-role=user]').length;
  if (count!==1) throw new Error(`Received ${count} questions, ${document.querySelectorAll('.chat .history').length} logs`);
  const after = await find(question) as HTMLTextAreaElement;
  if (after.value!=='次の質問の下書き') throw new Error(`Retry lost draft: length ${after.value.length}, remounted ${after!==draft}`);
  await click('.composer .chat-model:enabled');
  await find(`${effort}[aria-pressed=true]`,'高');
  await find(`${popup} .model-option[aria-pressed=true]`,'Claude Opus 5.5');
  await click(`${popup} .model-default`,'デフォルト');
  await find('.chat-model[data-custom=false]','低');
  navigate('Escape');
  await waitFor(()=>!document.querySelector(popup));
  await changeDefaults('test');
  await find('.chat-model[data-custom=false]','test');
  after.focus();
  await type(question,'/clear');
  await find(active,'/clear');
  after.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',bubbles:true,cancelable:true}));
  await find('.fresh-session');
  await type(question,'区切り後の質問');
  await attach('paste');
  await find('.chat-attachments small','test / test');
  await click('.composer button.primary:enabled','質問を送信');
  await find('.chat article[data-role=assistant]','区切りを確認しました');
  await find('.session-divider','新しいセッション');
  await find('.chat article','再送できました');
  await preview('.chat article .sent-images');
  if (document.querySelector('.chat-attachments')) throw new Error('Image remained in draft');
  if (document.querySelector('.fresh-session')) throw new Error('Session reset still pending');
  (await find(`${question}:enabled`)).focus();
  await type(question,'/com');
  await find(active,'/compact');
  (await find(question)).dispatchEvent(new KeyboardEvent('keydown',{key:'Tab',bubbles:true,cancelable:true}));
  await find('.composer [role=status]','前の要約');
  await type(question,'/compact 決定を残す');
  await click('.composer button.primary:enabled','会話を圧縮');
  await click('.chat-recap summary','トークン');
  await find('.chat-recap[open] div','区切り後の要点');
  await type(question,'/compact ');
  await click('.composer button.primary:enabled','会話を圧縮');
  await find('.chat-running','圧縮できる新しい会話はありません');
  await click('.chat-running button[aria-label="閉じる"]');
  await click('aside .thread-create:enabled');
  await waitFor(()=>!document.querySelector('.agents .thread-bar'));
  await find('.composer .chat-model:enabled','test');
  const enter=async(metaKey=false)=>{
    const field=await find(`${question}:enabled`);
    field.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',metaKey,bubbles:true,cancelable:true}));
  };
  (await find(`${question}:enabled`)).focus();
  await type(`${question}:enabled`,'待機列を検証');
  await find('.composer button.primary:enabled','質問を送信');
  await enter();
  await find('.chat-running');
  await type(question,'送信前');
  await openReferences();
  await click('.reference-picker .search-scopes button','チャット');
  await type('.reference-picker input','検索用 #11。');
  await click('.reference-results .chat-results button','履歴の発言 #11。');
  await click('.reference-review button','参照に追加');
  await attach('drop');
  await enter();
  await find('.waiting-text','送信前');
  await preview('.waiting-images button[aria-label="添付画像 1"]');
  await click('.waiting-images button[aria-label="画像 1 を外す"]');
  await waitFor(()=>!document.querySelector('.waiting-images'));
  await type(question,'追加で確認');
  await click('.waiting-actions button[aria-label="待機中の質問を編集"]');
  await click('.chat-queue .reference-chips summary','検索用の会話');
  await find('.chat-queue .reference-chips pre','履歴の発言 #11。');
  await click('.chat-queue .reference-chips button[aria-description="参照を外す"]');
  await type('.chat-queue textarea','編集後');
  await click('aside .thread-create:enabled');
  await waitFor(()=>!document.querySelector('.agents .thread-bar'));
  await waitFor(()=>!document.querySelector('.chat-running'));
  await type(`${question}:enabled`,'並行の質問');
  await enter();
  await find('.chat article[data-role=assistant]','別の会話を確認');
  await click(history);
  await click('.thread-picker [data-choice]','待機列を検証');
  await find('.chat-running .run-time');
  await waitFor(()=>document.querySelector<HTMLTextAreaElement>('.chat-queue textarea')?.value==='編集後');
  if (document.querySelector('.chat-queue .reference-chips')) throw new Error('Removed queued reference returned');
  await click('.chat-queue form button','保存');
  await find('.waiting-text','編集後');
  if ((await find(question) as HTMLTextAreaElement).value!=='追加で確認') throw new Error('Queue editing replaced the draft');
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'Meta',metaKey:true,bubbles:true}));
  await find('.composer button[data-mode=steer]:enabled','追加指示');
  await enter(true);
  window.dispatchEvent(new KeyboardEvent('keyup',{key:'Meta',bubbles:true}));
  await find('.chat article .sent-meta .steer-label','追加指示');
  await find('.chat article[data-role=assistant]','追加指示を確認');
  await find('.chat article[data-role=user]','編集後');
  await waitFor(()=>!document.querySelector('.chat-queue'));
  await type(question,'/clear');
  await enter();
  await find('.fresh-session');
  await type(question,'未保存で失敗');
  await enter(true);
  await find('.chat-queue strong','新しいセッション');
  await type(question,'再開後の質問');
  await enter();
  await find('.waiting-text','再開後の質問');
  await click('.composer .composer-send:enabled','中止');
  await find('.chat-failure[data-status=cancelled]');
  await click('.chat-queue header button','再開');
  await find('.waiting-error','smoke-not-accepted');
  await click('.waiting-error button','スキップして続行');
  await find('.chat article[data-role=assistant]','再開と区切りを確認');
  await waitFor(()=>!document.querySelector('.chat-queue'));
  if (document.querySelectorAll('.chat .session-divider').length!==1) throw new Error('Incorrect session boundary count');

  await click('aside .thread-create:enabled');
  await waitFor(()=>!document.querySelector('.agents .thread-bar'));
  await find(approval('autoReview'));
  for (const [prompt,decision,before,after,reply] of [
    ['文字サイズの変更を見送る','拒否',14,17,'変更を見送りました'],
    ['文字サイズを変更して開く','変更を保存',14,17,'文字サイズを開きました'],
    ['文字サイズを元に戻す','変更を保存',17,14,'元のサイズに戻しました'],
  ] as const) {
    await type(`${question}:enabled`,prompt);
    await click('.composer button.primary:enabled','質問を送信');
    await find('.tool-review','設定の変更を確認');
    await find('.review-fallback','AI 審査を利用できません');
    await find('.setting-diff dt','文字サイズ');
    await find('.setting-diff [aria-label="変更前"]',`${before} pt`);
    await find('.setting-diff [aria-label="変更後"]',`${after} pt`);
    await click('.tool-review button:enabled',decision);
    if (prompt==='文字サイズを変更して開く') {
      const control = await find('.settings-pages [data-category="appearance"]:not([hidden]) [data-setting="appearance.textSize"] input') as HTMLInputElement;
      await waitFor(()=>document.activeElement===control && control.value==='17');
      await click('.settings-dialog button','閉じる');
    }
    await find('.chat article[data-role=assistant]',reply);
    await waitFor(()=>document.documentElement.style.fontSize===`${decision==='拒否' ? before : after}px`);
  }
  await type(`${question}:enabled`,'作業フォルダの設定を開いて');
  await click('.composer button.primary:enabled','質問を送信');
  const folder = await find('.settings-pages [data-category="files"]:not([hidden]) [data-setting="agents.workingDirectory"]');
  await find('.chat-files .location-section button:enabled');
  await waitFor(()=>document.activeElement===folder);
  await click('.settings-dialog button','閉じる');
  await find('.chat article[data-role=assistant]','作業フォルダを開きました');
  await type(`${question}:enabled`,'会話を整理して');
  await click('.composer button.primary:enabled','質問を送信');
  const summary=await find('.thread-review','整理の練習 26');
  if (summary.innerText.includes('未読の回答')) throw new Error('Search shared message text');
  await click('.tool-review button:enabled','今回だけ共有');
  await find('.thread-review-message','未読の回答 26');
  const sent=await find('.thread-review-message[data-own][aria-label="自分の発言"]','整理の練習 26');
  if (sent.innerText.includes('あなた') || sent.innerText.startsWith('·')) throw new Error('Unexpected sender label in shared messages');
  await find('.thread-review-message:not([data-own]) small','AI ·');
  await click('.review-size[aria-label="確認内容を広げる"]');
  const details=await find('dialog.review-expanded[open] .thread-review-message','未読の回答 26');
  if (details.scrollWidth>details.clientWidth+1) throw new Error('Clipped shared text');
  await click('dialog.review-expanded .review-size');
  await click('.tool-review button:enabled','今回だけ共有');
  await find('.thread-review','今後の検討');
  await click('.tool-review button:enabled','個人チャットを作成');
  await find('.thread-review-change','次回の検討事項');
  await click('.tool-review button:enabled','会話名を変更');
  await find('.thread-review-prompt','発表の要点を抽出');
  await click('.tool-review button:enabled','新しい会話で開始');
  await find('.thread-review','実行状態と回答の先頭');
  await click('.tool-review button.primary:enabled');
  await find('.thread-review-prompt','見出しを付けて');
  await click('.tool-review button:enabled','依頼を送信');
  await find('.chat article[data-role=assistant]','空の会話を用意しました');
  const route=await find('.thread-review-route','発表の準備');
  if (!route.innerText.includes('2000') || !route.innerText.includes('test / test') || route.scrollWidth>route.clientWidth+1) throw new Error('Missing sharing scope');
  await find('.thread-review','整理の練習 26');
  localStorage.setItem('smoke-related-window','open');
  await click('.related-row[data-state=running] .related-open','見出しを付けて');
  await waitFor(()=>localStorage.getItem('smoke-related-window')==='ready',25_000);
  await click('.tool-review button:enabled','今回だけ共有');
  await waitFor(()=>localStorage.getItem('smoke-related-window')==='answered' && !document.querySelector('.tool-review'),25_000);
  localStorage.removeItem('smoke-related-window');
  const notice=await find('.chat article[data-origin=notice]','発表用の見出しが届きました');
  if (!notice.innerText.includes('発表の準備')) throw new Error('Missing source chat');
  const related=await find('.related-row[data-state=completed]','見出しを付けて');
  const group=related.closest('.related-chats');
  if (!group?.previousElementSibling?.textContent?.includes('空の会話を用意しました') || group.querySelector('.related-count')?.textContent!=='2') throw new Error('Detached requests');
  if (!notice.querySelector('.notice-status[data-state=completed] time') || getComputedStyle(notice).borderTopWidth!=='0px') throw new Error('Incorrect result timestamp or border');
  if (related.scrollWidth>related.clientWidth+1) throw new Error('Clipped chat link');
  await click('.related-toggle[aria-expanded=true]');
  await waitFor(()=>!document.querySelector('.related-row'));
  await click('.related-toggle[aria-expanded=false]');
  await find('.related-open','発表の準備');
}
