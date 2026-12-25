import type { ToolAccess } from "../src/contract/provider";

export async function exerciseCalendarChat(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor:(check:()=>boolean)=>Promise<void>,
) {
  const click=async (selector:string,label?:string)=>(await find(selector,label)).click();
  const question='.composer textarea[aria-label="質問"]';
  const starter='.calendar-starters button';
  const send='.composer button.primary:enabled';
  const decision='.tool-review button:enabled';
  async function toggle(enabled:boolean) {
    await click('button[aria-label="設定"]');
    await click('.settings-pages nav button','カレンダー');
    const label=await find('.settings-pages [data-category="calendar"]:not([hidden]) label','今後 7 日の予定');
    const control=label.querySelector('input')!;
    if (control.checked===enabled) throw new Error('Unexpected calendar setting');
    control.click();
    await click('.settings-dialog .session button:enabled','閉じる');
    await waitFor(()=>!document.querySelector('.settings-dialog[open]'));
  }
  async function ask(label:string,contains:string) {
    await click(starter,label);
    const field=await find(question) as HTMLTextAreaElement;
    await waitFor(()=>field.value.includes(contains) && document.activeElement===field);
    if (document.querySelector('.tool-review, .calendar-starters')) throw new Error('Calendar example must only fill the draft');
    await click(send,'質問を送信');
    const route=await find('.tool-review .calendar-route','Mac のカレンダー');
    if (!route.innerText.includes('test / test')) throw new Error('Missing calendar destination');
  }
  const fresh='aside .thread-create:enabled';
  await click(fresh);
  await find(question);
  if (document.querySelector(starter)) throw new Error('Unexpected disabled calendar entry');
  await toggle(true);
  await ask('明日の空き時間','明日の9時');
  const busy=await find('.calendar-preview','2 区間');
  await find('.calendar-preview .calendar-incomplete','空き時間は確定できません');
  if (/製品定例|佐藤|休暇|会議室/.test(busy.innerText)) throw new Error('Busy preview included event data');
  await click(decision,'拒否');
  await find('.chat article[data-role=assistant]','空き時間の共有を見送りました');
  await click('.work-toggle[aria-expanded=false][aria-description="操作 1 件"]');
  await click('.chat-operation[data-state=declined] summary','空き時間を確認');
  await find('.operation-info','この操作は名前と状態だけを記録します。');
  await click(fresh);
  await ask('今日の予定','今日の残り');
  const list=await find('.calendar-preview','製品定例');
  await find('.calendar-directory','仕事（既定）');
  await find('.calendar-directory','書き込み可能');
  if (list.querySelector('.calendar-incomplete')) throw new Error('Warning outlived partial result');
  if (!list.innerText.includes('終日') || !list.innerText.includes('翌日の予定') || list.querySelectorAll('li').length!==4 || /佐藤|会議室|meet.google/.test(list.innerText)) {
    throw new Error('Incorrect calendar list disclosure');
  }
  await click(decision,'今回だけ共有');
  const details=await find('.tool-review .calendar-preview','会議室 1');
  if (!details.innerText.includes('佐藤、田中') || !details.innerText.includes('<img src="fake">') ||
      details.querySelector('img,iframe,script,a') || details.scrollWidth>details.clientWidth) throw new Error('Incorrect event detail preview');
  await click(decision,'今回だけ共有');
  const change=await find('.calendar-edit','会議室 2');
  if (!change.innerText.includes('この回だけ') || !change.innerText.includes('Fixture') || !change.innerText.includes('会議室 1') ||
      !change.innerText.includes('この項目を消去') || change.querySelector('img,iframe,script,a') || change.scrollWidth>change.clientWidth) {
    throw new Error('Incorrect event change preview');
  }
  await click(decision,'変更を適用');
  await find('.tool-review button.danger:enabled','この予定を削除');
  await find('.calendar-edit','会議室 2');
  await click(decision,'拒否');
  await find('.chat article[data-role=assistant]','予定の個別確認が完了しました');
  await click('.work-toggle[aria-expanded=false][aria-description="操作 4 件"]');
  await find('.chat-operation[data-state=declined] summary','カレンダーの予定を削除');
  const actions=await find('.operation-list','予定の詳細を確認');
  if (actions.querySelectorAll('[data-state=completed]').length!==3 || /製品定例|佐藤|会議室|meet.google/.test(actions.textContent!)) throw new Error('Incorrect calendar operation history');
  await click(fresh);
  await find(starter);
  await toggle(false);
  await waitFor(()=>!document.querySelector(starter));
}

export async function calendarReply(request:string,tools:ToolAccess) {
  if (request.startsWith('明日の9時')) {
    const result=JSON.parse(await tools.execute('calendar_freebusy_query',{}));
    if (result.success!==false || !result.error.includes('Declined') || result.busy) throw new Error('Decline was ignored');
    return '空き時間の共有を見送りました';
  }
  const list=JSON.parse(await tools.execute('calendar_event_list',{}));
  if (list.events?.length!==4 || !list.events.some((item:{title:string})=>item.title==='翌日の予定') || /佐藤|会議室|meet.google/.test(JSON.stringify(list))) throw new Error('Unexpected event result');
  const {event_id,calendar_id,provider,start}=list.events.find((item:{title:string})=>item.title==='製品定例');
  const result=JSON.parse(await tools.execute('calendar_event_get',{event_id,calendar_id,provider,start}));
  if (result.event?.location!=='会議室 1' || result.event.meeting_url!=='https://meet.google.com/test') throw new Error('Missing approved detail');
  const occurrence={event_id,calendar_id,provider,event_start:start};
  const update=JSON.parse(await tools.execute('calendar_event_update',{...occurrence,location:'会議室 2',description:''}));
  if (!update.success || update.action!=='update' || /会議室|佐藤|Fixture/.test(JSON.stringify(update))) throw new Error('Incorrect update result');
  const deletion=JSON.parse(await tools.execute('calendar_event_delete',occurrence));
  if (deletion.success!==false || !deletion.error.includes('Declined')) throw new Error('Deletion was not denied');
  return '予定の個別確認が完了しました';
}
