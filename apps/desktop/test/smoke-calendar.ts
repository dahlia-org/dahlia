export async function exerciseCalendar(
  find: (selector: string, text?: string) => Promise<HTMLElement>,
  waitFor: (check: () => boolean) => Promise<void>,
  record?: (tab: string) => Promise<void>,
) {
  const settings = await find('button[aria-label="設定"]');
  const category = '.settings-pages [data-category="calendar"]:not([hidden])';
  const links = '.settings-pages [data-category="meetingLinks"]:not([hidden])';
  const close = '.settings-dialog .session button:enabled';
  async function linkSettings() {
    (await find('.settings-pages nav button', '会議リンク')).click();
    await find(`${links} .link-actions button:enabled`, 'アプリを再確認');
    const page = await find(links);
    const select = (name:string) => page.querySelector<HTMLSelectElement>(`select[name=meetingLink${name}]`)!;
    const common = select('Default'), meet = select('GoogleMeet'), zoom = select('Zoom');
    if (page.scrollWidth > page.clientWidth || page.querySelectorAll('select').length !== 5 ||
        common.options.length !== 2 || meet.querySelector('option[value="application:us.zoom.xos"]') ||
        !zoom.querySelector('option[value="application:us.zoom.xos"]') || zoom.querySelector('option[value="application:test.meet"]')) {
      throw new Error('Invalid meeting application choices or layout');
    }
    return {common,meet,zoom};
  }
  function choose(control:HTMLSelectElement, value:string) {
    control.value = `application:${value}`;
    control.dispatchEvent(new Event('change',{bubbles:true}));
  }
  async function open() {
    settings.click();
    (await find('.settings-pages nav button', 'カレンダー')).click();
    return (await find(`${category} label`, '今後 7 日の予定')).querySelector('input')!;
  }
  async function setJoinPreferences(enable:boolean) {
    const calendar=await open();
    if (calendar.checked===enable) throw new Error('Unexpected calendar state before joining');
    calendar.click();
    const apps=await linkSettings();
    if (enable) {
      choose(apps.common,'test.browser');
      await waitFor(()=>apps.zoom.selectedOptions[0]?.text.includes('Fixture Browser'));
      choose(apps.meet,'test.meet');
      await waitFor(()=>apps.meet.value==='application:test.meet');
    } else {
      (await find(`${links} button`, '標準の値に戻す')).click();
      await waitFor(()=>apps.meet.value==='inherit' && apps.common.value==='system');
    }
    (await find('.settings-pages nav button','録音と文字起こし')).click();
    (await find('.processing-grid button[data-page=screenshots]')).click();
    const follow=await find('[data-category=screenshots]:not([hidden]) input[name=screenshotWindow]:enabled') as HTMLInputElement;
    if (follow.checked===enable) throw new Error('Unexpected meeting capture setting');
    follow.click();
    (await find(close)).click();
    await waitFor(()=>!document.querySelector('.settings-dialog[open]'));
  }
  if (record) {
    window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
    await find('.home');
    await setJoinPreferences(true);
    (await find('.home .agenda-item','製品定例')).click();
    await record('会議情報');
    const join='.linked-event .event-actions';
    const preview=await find(join,'会議に参加');
    const button=await find(`${join} button.join:enabled`,'会議に参加');
    const scope=button.innerText;
    if (preview.scrollWidth>preview.clientWidth || !scope.includes('会議に参加・録音')) throw new Error('Missing recording label or overflow');
    if (!scope.includes('会議ウィンドウのみ自動撮影') || !scope.includes('ライブ Canvas への送信なし')) throw new Error('Missing join scope');
    button.click();
    await waitFor(()=>document.querySelector<HTMLInputElement>('input.meeting-title')?.value==='製品定例');
    const capture=await find('.recording-dock .capture-choice[data-target=window]','Mock meeting');
    capture.dispatchEvent(new KeyboardEvent("keydown",{key:"Enter",bubbles:true,cancelable:true}));
    (await find('.capture-menu [role=menuitemradio]','未設定')).click();
    await find('.capture-choice[data-target=off]');
    await find('.recording-dock #action.stop','停止');
    await record('文字起こし');
    await find('.recording-dock input[name=liveCaptionEnabled]:checked');
    if (document.querySelector('.live-captions')) throw Error('Duplicate captions in meeting');
    await new Promise(resolve=>setTimeout(resolve,7000));
    (await find('.recording-dock #action.stop','停止')).click();
    await find('select[aria-label="文字起こしの版"] option','ライブ初版');
    await find('.line p','こんにちは');
    await find('.session button:enabled','再文字起こし');
    await setJoinPreferences(false);
    await record('会議情報');
    const toggle = await find('.linked-attendees button[aria-expanded=false]','22人');
    if (document.querySelector('.invitee-list')) throw new Error('Unexpected contact disclosure');
    toggle.click();
    (await find('.invitee-list button','残り2人')).click();
    await waitFor(()=>document.querySelectorAll('.invitee-list li').length===22);
    const search = await find('.invitee-list input') as HTMLInputElement;
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,'value')!.set!.call(search,'GUEST5@');
    search.dispatchEvent(new Event('input',{bubbles:true}));
    await waitFor(()=>document.querySelectorAll('.invitee-list li').length===1);
    const match=await find('.invitee-list li','佐藤');
    if (!match.innerText.includes('guest5@example.org') || match.scrollWidth>match.clientWidth) throw new Error('Incorrect invitee filter or layout');
    toggle.click();
    await waitFor(()=>!document.querySelector('.invitee-list'));
    await record('文字起こし');
    return;
  }
  const enabled = await open();
  if (enabled.checked) throw new Error('Calendar was not opt-in');
  const picker=`${category} .calendar-picker[data-provider=mac]`;
  const choices=`${picker} .calendar-choices label`;
  (await find(`${picker} button`,'すべての予定表')).click();
  const work=await find(choices,'標準');
  if (!work.innerText.includes('仕事') || !work.innerText.includes('Fixture')) throw new Error(`Missing calendar identity: ${work.innerText}`);
  work.click();
  await find(`${choices} input:checked:disabled`);
  (await find(choices,'チーム')).click();
  const directory=await find(picker,'2 件を選択中');
  if (directory.scrollWidth>directory.clientWidth || directory.innerText.includes('work')) throw new Error('Invalid calendar layout or raw ID');
  enabled.click();
  (await find(`${category} input[name=includeAllDay]:enabled`)).click();
  const initial = await linkSettings();
  if (initial.common.value !== 'system' || initial.meet.value !== 'inherit') throw new Error('Non-default meeting apps');
  choose(initial.common,'test.browser');
  await waitFor(() => initial.zoom.selectedOptions[0]?.text.includes('Fixture Browser'));
  choose(initial.meet,'test.meet');
  await waitFor(() => initial.meet.value === 'application:test.meet');
  (await find(close)).click();
  await find('.home .agenda-list .calendar-incomplete','空き時間は確定できません');
  await find('.home .agenda-warning button','カレンダー設定を開く');
  await find('.home .agenda-item','製品定例');
  if (document.querySelectorAll('.home .agenda-item').length!==2) throw new Error('Unexpected unselected event');
  (await find('.home .agenda-warning button','カレンダー設定を開く')).click();
  await find(category);
  (await find(`${picker} button`,'2 件を選択中')).click();
  await find(`${picker} .calendar-unavailable`,'1 件が見つかりません');
  (await find(`${picker} button`,'見つからない予定表を外す')).click();
  await find(`${picker} button`,'1 件を選択中');
  (await find(close)).click();
  await waitFor(()=>!document.querySelector('.settings-dialog[open], .home .calendar-incomplete'));
  await find('.home .agenda-item', '製品定例');
  (await find('.home .agenda-more button','スケジュールを表示')).click();
  await find('.schedule .schedule-day');
  await backHome();
  const day = await find('.home .agenda-item', '終日');
  const application = await find('.home .agenda-sources button:enabled','Mac のカレンダー');
  if (document.querySelectorAll('.home .agenda-sources button').length!==1) throw new Error('Unexpected calendar application');
  application.click();
  await waitFor(()=>application.matches(':enabled'));
  await find('.home .agenda-heading span','2');
  if (document.querySelectorAll('.home .agenda-item').length !== 2) throw new Error('Unexpected calendar filter');
  if (document.querySelector('.home .agenda-list')?.textContent?.includes('翌日の予定')) throw new Error('Tomorrow leaked into today');
  async function info(title:string) {
    await waitFor(()=>document.querySelector<HTMLInputElement>('input.meeting-title')?.value===title);
    await find('.tabs [role=tab][aria-selected=true]','メモ');
    if (document.querySelector('.event-sheet[open]')) throw Error('Unexpected event dialog');
    (await find('.tabs [role=tab]','会議情報')).dispatchEvent(new MouseEvent("mousedown",{bubbles:true}));
    await find('.linked-event',title);
  }
  async function backHome() {
    (await find('button[aria-label="戻る"]:enabled')).click();
    await find('.home .agenda-item','製品定例');
  }
  day.click();
  await info('チーム休暇');
  const dialog = '.linked-event';
  await find('.meeting-participants .event-people button[aria-expanded=false]');
  const toggle = await find(`${dialog} .event-people button[aria-expanded=false]`);
  const names = await find(`${dialog} .event-people span`);
  const collapsed = names.parentElement!.clientHeight;
  if (collapsed > parseFloat(getComputedStyle(names).lineHeight)+1 || collapsed >= names.offsetHeight) throw new Error('Long participant list not clipped');
  toggle.click();
  await waitFor(()=>toggle.getAttribute('aria-expanded')==='true' && names.parentElement!.clientHeight>=names.offsetHeight);
  window.dispatchEvent(new Event('focus'));
  await new Promise(resolve=>setTimeout(resolve,250));
  if (!toggle.isConnected || toggle.ariaExpanded!=='true') throw Error('Reload collapsed participants');
  toggle.click();
  await waitFor(()=>names.parentElement!.clientHeight===collapsed);
  if (document.querySelector(`${dialog} input`) || document.querySelector<HTMLElement>(`${dialog} button.join`)?.innerText.includes("録音")) throw new Error('All-day actions');
  await backHome();
  (await find('.home .agenda-item','製品定例')).click();
  await info('製品定例');
  await find(`${dialog} .event-body`, '確認する項目');
  const preview = await find(dialog, '会議室 1');
  if (preview.querySelector('.event-people button') || preview.querySelector('.event-actions')!.getBoundingClientRect().bottom >
      preview.querySelector('.event-body')!.getBoundingClientRect().top) throw new Error('Incorrect calendar actions or participant disclosure');
  if (preview.scrollWidth > preview.clientWidth || preview.querySelector('img,script,iframe')) throw new Error('Invalid preview');
  async function openLink(selector:string, label:string) {
    const button = await find(`${dialog} ${selector}:enabled`, label);
    button.click();
    await new Promise(resolve => setTimeout(resolve, 0));
    await waitFor(() => button.matches(':enabled'));
    const error = preview.querySelector('[role=alert]');
    if (error) throw new Error(`${label}: ${error.textContent}`);
  }
  await openLink('.calendar-page', 'カレンダーで開く');
  const joinButton=await find(`${dialog} .event-actions button.join`, '会議に参加');
  if (!joinButton.innerText.includes('録音')) throw new Error('Missing visible recording effect');
  await find(`${dialog} .event-actions input[role=switch]`);
  (await find(`${dialog} input:enabled`)).click();
  await find('.linked-event input:checked:enabled');
  await backHome();
  (await find('#sidebar-meetings')).click();
  const next = await find('aside .agenda-item:has(.reserved)');
  const hint = '.event-hint:popover-open';
  function hover() { next.dispatchEvent(new PointerEvent('pointerover',{bubbles:true,pointerType:'mouse'})); }
  const quickJoin=next.closest('.agenda-row')!.querySelector<HTMLButtonElement>('.agenda-join')!;
  quickJoin.click();
  await waitFor(()=>quickJoin.matches(':enabled'));
  hover();
  if (document.querySelector(hint)) throw new Error('Hover preview opened without a delay');
  const card = await find(hint,'確認する項目');
  const bounds = card.getBoundingClientRect();
  if (!card.querySelector("time")?.offsetWidth || bounds.height > 400 || next.offsetHeight > 40 || !next.parentElement?.querySelector(".agenda-join") ||
      bounds.left < 0 || bounds.right > innerWidth || bounds.bottom > innerHeight || bounds.top < 0 ||
      card.querySelector('img,script,iframe,a') || card.innerText.split('別館 2').length!==2 || card.innerText.split('会議室 1').length!==2 ||
      !card.innerText.includes('Google Meet') || !card.innerText.includes('1時間') || next.getAttribute('aria-describedby')!==card.id) {
    throw new Error(`Invalid event hint: ${card.innerText} ${JSON.stringify(bounds)}`);
  }
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'Escape'}));
  await waitFor(()=>!document.querySelector(hint));
  hover();
  await find(hint,'別館 2');
  next.closest('.agenda-list')!.dispatchEvent(new Event('scroll'));
  await waitFor(()=>!document.querySelector(hint));
  next.click();
  await info("製品定例");
  await find(`${dialog} .event-body`, '別館 2');
  (await find(`${dialog} input:checked:enabled`)).click();
  await waitFor(() => !document.querySelector('.agenda-item .reserved'));
  await backHome();
  (await find('#sidebar-meetings')).click();
  await find('aside .sidebar-schedule .agenda-item','製品定例');
  await find('aside .sidebar-schedule .agenda-item','翌日の予定');
  if (document.querySelector('aside .agent-sidebar')) throw new Error('Agent list leaked into meetings');
  const disable = await open();
  (await find(`${picker} button`,'1 件を選択中')).click();
  (await find(`${picker} button`,'すべての予定表に戻す')).click();
  await find(`${picker} button`,'すべての予定表');
  if (!document.querySelector(`${category} input[name=includeAllDay]:checked`)) throw new Error('Lost calendar filter');
  disable.click();
  const reopened = await linkSettings();
  if (reopened.common.value !== 'application:test.browser' || reopened.meet.value !== 'application:test.meet' ||
      reopened.zoom.value !== 'inherit') throw new Error('Lost meeting link preferences');
  (await find(`${links} button`, '標準の値に戻す')).click();
  await waitFor(() => reopened.common.value === 'system' && reopened.meet.value === 'inherit');
  (await find(close)).click();
  await waitFor(() => !document.querySelector('dialog[open], .home .agenda, aside .agenda-item'));
}
