export async function exerciseNavigation(
  find: (selector: string, text?: string) => Promise<HTMLElement>,
  type: (selector: string, value: string) => Promise<void>,
  waitFor: (check: () => boolean) => Promise<void>,
  tab: (name: string) => Promise<void>,
) {
  const toggle=await find('button[aria-label="サイドバーを閉じる"]');
  const search=await find('button[aria-label="検索"]');
  const back=await find('button[aria-label="戻る"]');
  const forward=await find('button[aria-label="進む"]');
  const trace=(window as Window & {smokeTrace?:(input:{step:string;saveFailure?:number;menuAction?:"meeting"|"chat";})=>Promise<void>}).smokeTrace!;
  function navigationPositions() {
    let edge=80;
    return [toggle,search,back,forward].map(button=>{
      const rect=button.getBoundingClientRect();
      const center=rect.left+rect.width/2;
      if (rect.left<edge || rect.right>222 ||
          rect.top+rect.height/2!==26 || !button.contains(document.elementFromPoint(center,26))) {
        throw new Error(`Misplaced navigation button: ${button.ariaLabel}`);
      }
      edge=rect.right;
      return center;
    }).join();
  }
  const positions=navigationPositions();
  if (!back.matches(':disabled') || !forward.matches(':disabled')) throw new Error('Unexpected initial history');
  const sideTabs=await find('aside [role=tablist]');
  const meetings=await find('#sidebar-meetings[aria-selected=true]','ミーティング');
  const settings=await find('aside .sidebar-footer [aria-label="設定"]');
  await find('aside > nav > .new-meeting:first-child .quick-record:enabled[aria-label="クイック録音"][aria-description="新しいミーティングで録音を始める"]');
  if (document.querySelector('.workspace-bar #action')) throw Error('Quick recording left in the workspace bar');
  if (document.querySelector('.recording-dock')) throw Error('Unexpected idle recording dock');
  const title=await find('.home header h2','ダッシュボード');
  const workspace=await find('.breadcrumbs .path','ワークスペース');
  workspace.dispatchEvent(new PointerEvent("pointerover",{pointerType:"mouse",bubbles:true}));
  await find('.crumb-menu:popover-open h3','ワークスペース');
  await find('.crumb-menu:popover-open button.row','ワークスペース');
  window.dispatchEvent(new Event('resize'));
  await waitFor(()=>!document.querySelector('.crumb-menu:popover-open') && workspace.getAttribute('aria-expanded')==='false');
  const centerY=(node:Element)=>node.getBoundingClientRect().top+node.getBoundingClientRect().height/2;
  if (Math.abs(centerY(title)-centerY(meetings))>1 || settings.parentElement!.getBoundingClientRect().right-settings.getBoundingClientRect().right>16) {
    throw new Error('Misaligned dashboard heading or settings button');
  }
  if (sideTabs.querySelectorAll('[role=tab]').length!==3 || sideTabs.querySelectorAll('span').length!==1 ||
    settings.getBoundingClientRect().bottom<innerHeight-20 || document.querySelector('.workspace-bar :is(.panel-button,[aria-label="録音パネル"],[aria-label="設定"])')) {
    throw new Error('Incorrect sidebar controls');
  }
  const arrow=(item:HTMLElement,key:string)=>item.dispatchEvent(new KeyboardEvent('keydown',{key,bubbles:true,cancelable:true}));
  const divider=await find('aside [role=separator][aria-label="サイドバーの幅"]');
  const initialWidth=divider.parentElement!.getBoundingClientRect().width;
  const sidebarWidth=()=>Math.round(divider.parentElement!.getBoundingClientRect().width);
  arrow(divider,'End');
  if (sidebarWidth()!==420 || localStorage.getItem('sidebar-width')!=='420') throw Error('Sidebar maximum width not saved');
  arrow(divider,'Home');
  if (sidebarWidth()!==240 || divider.getAttribute('aria-valuenow')!=='240') throw Error('Sidebar minimum width not exposed');
  navigationPositions();
  arrow(divider,'ArrowRight');
  if (sidebarWidth()!==250) throw Error('Sidebar keyboard resize failed');
  toggle.click();
  await waitFor(()=>!document.querySelector('aside'));
  toggle.click();
  const restoredDivider=await find('aside .sidebar-divider');
  if (Math.round(restoredDivider.parentElement!.getBoundingClientRect().width)!==250 || restoredDivider.getAttribute('aria-valuenow')!=='250') {
    throw Error('Sidebar width not restored after reopening');
  }
  restoredDivider.dispatchEvent(new MouseEvent('dblclick',{bubbles:true}));
  if (localStorage.getItem('sidebar-width')!==null || restoredDivider.parentElement!.getBoundingClientRect().width!==initialWidth) {
    throw Error('Sidebar default width not restored');
  }
  const currentMeetings=await find('#sidebar-meetings');
  arrow(currentMeetings,'Home');
  await find('#sidebar-meetings[aria-selected=true]');
  if (document.querySelector('#sidebar-home')) throw Error('Unexpected sidebar tabs');
  await find('aside .sidebar-footer [aria-label="ダッシュボード"][aria-current=page]');
  arrow(currentMeetings,'ArrowRight');
  const projects=await find('#sidebar-projects[aria-selected=true]','プロジェクト');
  await find('aside .new-project');
  if (document.activeElement!==projects || document.querySelector('aside .new,aside .sidebar-inbox')) throw new Error('Project tab mixed directories');
  arrow(projects,'End');
  await find('#sidebar-chat[aria-selected=true]','チャット');
  await find('aside .sidebar-inbox');
  await find('aside .thread-create:enabled');
  if (document.querySelector('aside .new,aside .new-project,aside .meeting-row') || !document.querySelector(".home") ||
    !back.matches(':disabled') || !forward.matches(':disabled')) throw new Error('Sidebar tabs navigated the workspace');
  toggle.click();
  await waitFor(()=>!document.querySelector('aside'));
  await find('.workspace-bar [aria-label="設定"]');
  await find('.workspace-bar [aria-label="ダッシュボード"]');
  if (navigationPositions()!==positions) throw new Error('Navigation moved when sidebar closed');
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'2',ctrlKey:true,cancelable:true}));
  await find('.library h2','プロジェクト');
  back.click();
  await waitFor(()=>!!document.querySelector(".home"));
  forward.click();
  await find('.library h2','プロジェクト');
  search.click();
  await waitFor(()=>document.activeElement?.id==='search');
  if (document.querySelector('aside')) throw new Error('Search reopened sidebar');
  const modal=await find('.search-dialog[open]');
  await type('#search','検索テスト');
  await find('.search-dialog .search-scopes');
  await type('#search','');
  modal.click();
  await waitFor(()=>!document.querySelector('.search-dialog,aside'));
  toggle.click();
  await find('#sidebar-chat[aria-selected=true]');
  await find('aside .sidebar-inbox');
  (await find('#sidebar-meetings')).click();
  await find('aside .new');
  (await find('aside .dashboard-button')).click();
  await find('.home .dashboard-summary button','Bot の受信箱');
  back.click();
  await find('.library h2','プロジェクト');
  if (navigationPositions()!==positions) throw new Error('Navigation moved when sidebar opened');
  toggle.click();
  await waitFor(()=>!document.querySelector('aside'));
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'f',metaKey:true}));
  await waitFor(()=>document.activeElement?.id==='search');
  (await find('button[aria-label="絞り込み"]')).click();
  (await find('#meeting-filters:popover-open .filter-categories button', 'お気に入り')).click();
  (await find('#meeting-filters .filter-footer button', '完了')).click();
  (await find('button[aria-label="絞り込みを解除"]', 'お気に入り')).click();
  await waitFor(() => !document.querySelector('.filter-tag'));
  (await find('#search')).dispatchEvent(new KeyboardEvent('keydown',{key:'Escape',bubbles:true,cancelable:true}));
  await waitFor(()=>!document.querySelector('.search-dialog,aside'));
  toggle.click();
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  (await find('.dashboard-setup button', 'アクセス権を確認')).click();
  await find('.access-guide[aria-busy="false"] [data-permission="systemAudio"] [data-state]');
  await find('.access-guide [data-permission="screen"]', '音声の録音には不要');
  await trace({step:'new chat during settings',menuAction:'chat'});
  (await find('.settings-dialog button', '閉じる')).click();
  await waitFor(() => !document.querySelector('.settings-dialog'));
  if (!document.querySelector(".home")) throw new Error('New chat bypassed the settings dialog');
  await trace({step:'new personal chat from File',menuAction:'chat'});
  await find('.agent-location','チャット');
  await waitFor(()=>!!document.activeElement?.matches('.composer textarea:enabled'));
  back.click();
  await find('.home');
  (await find('.home header button', '新しいミーティング')).click();
  await waitFor(() => !!document.activeElement?.matches('.dahlia-document[contenteditable=true]')).catch(reason => {
    const focused = document.activeElement;
    const editor = document.querySelector('.dahlia-document');
    throw new Error(`${reason}: focus=${focused?.tagName}.${focused?.className} editor=${editor?.getAttribute('contenteditable')} tab=${document.querySelector('.tabs [role=tab][aria-selected=true]')?.textContent}`);
  });
  back.click();
  await find('.home header h2', 'ダッシュボード');
  (await find('#sidebar-meetings')).click();
  (await find("button.new")).click();
  await find('aside .quick-record[aria-description="新しいミーティングで録音を始める"]');
  const failSave=(saveFailure:number)=>trace({step:`save failure ${saveFailure}`,saveFailure});
  await failSave(1);
  await type("input.meeting-title", "保存の再試行");
  await find('[role="alert"]', "smoke-save-1");
  const unrelatedJournal = `pending-edit:${crypto.randomUUID()}`;
  const unrelatedValue = JSON.stringify({title:"保存の再試行"});
  localStorage.setItem(unrelatedJournal,unrelatedValue);
  const journal = document.documentElement.dataset.smokeJournal;
  if (!journal || !localStorage.getItem(journal)?.includes("保存の再試行")) throw new Error("Failed edit missing from journal");
  const original = JSON.parse(localStorage.getItem(journal)!);
  localStorage.setItem(journal + ":backup:100", JSON.stringify({...original, title:"旧形式の退避",note:"元の会議とは別のメモ"}));
  await failSave(2);
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await find('[role="alert"]', "smoke-save-2");
  if (document.querySelector(".home") || !localStorage.getItem(journal)) throw new Error("Left unsaved meeting");
  await failSave(3);
  const setItem = Storage.prototype.setItem;
  Storage.prototype.setItem = function(key, value) {
    if (key === journal) throw new DOMException("Storage full", "QuotaExceededError");
    setItem.call(this, key, value);
  };
  try {
    await type("input.meeting-title", "一時保存を再試行");
    await find('[role="alert"]', "smoke-save-3");
    if (!localStorage.getItem(journal)?.includes("保存の再試行")) throw new Error("Lost the previous recoverable edit");
  } finally {
    Storage.prototype.setItem = setItem;
    await failSave(0);
  }
  (await find('[role="alert"] button', "再試行")).click();
  await find("button.row", "一時保存を再試行");
  await waitFor(() => !localStorage.getItem(journal));
  if (localStorage.getItem(unrelatedJournal)!==unrelatedValue) throw new Error("Changed another workspace's pending edit");
  localStorage.removeItem(unrelatedJournal);
  await type("input.meeting-title","動作確認");
  await find("button.row","動作確認");

  const banners = ".window-errors [role=alert]";
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'2',ctrlKey:true,cancelable:true}));
  (await find('.library button', '新規プロジェクト')).click();
  await type(".library input[name=name]", "   ");
  await find('.editor-dialog button.primary:disabled', 'プロジェクトを作成');
  await trace({step: 'new meeting during modal edit', menuAction: 'meeting'});
  await find(banners, "ダイアログを閉じて");
  (await find('.editor-dialog button', 'キャンセル')).click();
  (await find('.editor-dialog button', '破棄')).click();
  await waitFor(() => !document.querySelector('dialog[open]'));
  back.click();
  (await find("#capture")).click();
  await find(banners, "smoke-capture");
  await tab("メモ");
  const capture = await find(banners, "smoke-capture");
  const panel = await find("main .panel");
  if (capture.getBoundingClientRect().top < panel.getBoundingClientRect().bottom) throw new Error("Banner overlaps meeting");
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await find(".library h2", "ダッシュボード");
  const storage = await find(".home .storage-summary:enabled", "ローカルストレージ使用量");
  const collapsed = storage.getBoundingClientRect();
  storage.click();
  await find(".storage-breakdown dt", "データベース（画像を含む）");
  const expanded = storage.getBoundingClientRect();
  if (expanded.left!==collapsed.left || expanded.width!==collapsed.width) throw Error("Storage card shifted on expansion");
  if (document.querySelectorAll(".storage-breakdown dd").length!==5) throw Error("Incomplete storage breakdown");
  storage.click();
  await waitFor(()=>!document.querySelector(".storage-breakdown"));
  await waitFor(() => !!document.querySelector(".home") && !document.querySelector('aside [aria-current=true]'));
  const date = await find('.home .recent-meeting small');
  const today=await find('aside .meeting-section h3 button[aria-expanded=true]','今日');
  today.click();
  await waitFor(()=>today.ariaExpanded==='false' && !today.closest('section')!.querySelector('.meeting-row'));
  today.click();
  await find('aside .meeting-section .meeting-row');
  if (date.parentElement!.getBoundingClientRect().right - date.getBoundingClientRect().right > 48) {
    throw new Error('Recent meeting date is not aligned to the trailing edge');
  }
  const library = await find('.home');
  const name = await find('.home .recent-meeting bdi');
  library.style.width='400px';
  const titleRect = name.getBoundingClientRect(), dateRect = date.getBoundingClientRect();
  library.style.removeProperty('width');
  if (dateRect.top<titleRect.bottom || Math.abs(dateRect.left-titleRect.left)>1 || titleRect.width<210) {
    throw new Error('The date crowds out the meeting name in a narrow window');
  }
  await find(banners, "ダイアログを閉じて");
  if (document.querySelectorAll(banners).length !== 1) throw new Error("Meeting error visible on Home");
  (await find("button.new")).click();
  await find("input.meeting-title");
  await find('.tabs [role=tab][aria-selected=true]', "メモ");
  if (document.querySelectorAll(banners).length !== 1) throw new Error("Meeting error leaked to new draft");
  (await find(`${banners} button`, "閉じる")).click();
  await waitFor(() => !document.querySelector(banners));
  (await find("button.row", "動作確認")).click();
  await waitFor(() => document.querySelector<HTMLInputElement>("input.meeting-title")?.value === "動作確認");
  await find('.tabs [role=tab][aria-selected=true]', "メモ");
  for (let occurrence = 0; occurrence < 2; occurrence++) {
    if (occurrence) (await find("#capture:enabled")).click();
    await find(banners, "smoke-capture");
    if (!occurrence) {
      (await find(`${banners} button`, "アクセス権を確認")).click();
      await find('.access-guide h2', 'Mac のアクセス権');
      (await find('.settings-dialog button', '閉じる')).click();
      await waitFor(() => !document.querySelector('.settings-dialog'));
    }
    (await find(`${banners} button`, "閉じる")).click();
    await waitFor(() => !document.querySelector(banners));
  }
}
