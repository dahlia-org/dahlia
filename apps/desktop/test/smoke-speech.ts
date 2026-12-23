export function speechFixture(home:string) {
  return `
    let speechFixture;
    function changeSmokeSpeech(action) {
      if (action==='start') {
        if (speechFixture || !meetings.active?.liveDraft) throw new Error('Expected live draft');
        const source = new store.constructor(${JSON.stringify(home)}+'/speech-fixture');
        const id = crypto.randomUUID();
        const {recording} = source.beginRecording(id,{id,title:'合成発話',created:Date.now(),note:''});
        let position=0;
        const append = () => {
          position++;
          source.live.append(recording,{source:position%2 ? 'mic' : 'system',startMs:position,endMs:position+1,text:'確認用の発話 #'+position+'。'});
        };
        for (let index=0;index<63;index++) append();
        const original = {confirmedHead:meetings.confirmedHead,confirmedLines:meetings.confirmedLines};
        const active = meetings.active.recording;
        meetings.confirmedHead = key => key===active ? source.live.head(recording) : 0;
        meetings.confirmedLines = (key,cursor) => {
          if (key!==active) throw new Error('Wrong recording');
          return source.live.page(recording,cursor);
        };
        speechFixture = {append,close:()=>{ Object.assign(meetings,original); source.close(); }};
      } else if (action==='append') speechFixture.append();
      else if (action==='stop') {
        speechFixture.close();
        speechFixture=undefined;
      }
    }`;
}

export async function exerciseSpeech(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor:(check:()=>boolean,timeoutMs?:number)=>Promise<void>,
) {
  const trace=(window as Window & {smokeTrace?:(input:{step:string;speech:string})=>Promise<void>}).smokeTrace!;
  const speech=(action:string) => trace({step:`speech ${action}`,speech:action});
  const earlier='.speech-controls button[aria-label="前の発話を表示"]:enabled';
  const later='.speech-controls button[aria-label="次の発話を表示"]:enabled';
  const text=(position:number) => `確認用の発話 #${position}。`;
  await find('.confirmed-speech[data-following=true]');
  await speech('start');
  await find('.speech-row p',text(63));
  const list=await find('.speech-list');
  async function atBottom() {
    try { await waitFor(() => list.scrollTop>0 && list.scrollHeight-list.clientHeight-list.scrollTop<2); }
    catch {
      throw new Error(`Live draft not at bottom: ${list.scrollTop}/${list.scrollHeight-list.clientHeight}, following: ${list.closest('.confirmed-speech')?.getAttribute('data-following')}`);
    }
  }
  await atBottom();
  const controls=await find('.speech-controls');
  if (controls.scrollWidth>controls.clientWidth+1 || list.scrollWidth>list.clientWidth+1 ||
      list.getBoundingClientRect().bottom>innerHeight || document.querySelector('.confirmed-speech + .empty')) throw new Error('Clipped live draft');
  await find('.speech-row:has([aria-label="マイク"])');
  await find('.speech-row:has([aria-label="Mac"])');
  list.scrollTop=47;
  list.style.paddingBottom='24px';
  await find('.confirmed-speech[data-following=false]');
  list.style.removeProperty('padding-bottom');
  await speech('append');
  await find('.speech-follow','新しい発話へ');
  if (Math.abs(list.scrollTop-47)>1 || list.innerText.includes(text(64))) throw new Error(`Moved away from reading position: ${list.scrollTop}, replaced: ${list.innerText.includes(text(64))}`);
  (await find(earlier)).click();
  await find('.speech-row p',text(4));
  (await find(earlier)).click();
  await find('.speech-row p',text(1));
  if (document.querySelector(earlier) || list.querySelectorAll('.speech-row').length!==3) throw new Error('Skipped first page');
  (await find(later)).click();
  await find('.speech-row p',text(33));
  (await find('.speech-follow','新しい発話へ')).click();
  await find('.speech-row p',text(64));
  await atBottom();
  (await find('.speech-controls button[aria-label="最初の発話へ"]:enabled')).click();
  await find('.speech-row p',text(1));
  if (list.scrollTop!==0 || list.querySelectorAll('.speech-row').length!==30) throw new Error('First utterance not visible');
  (await find('.speech-follow','新しい発話へ')).click();
  await find('.speech-row p',text(64));
  await atBottom();
  (await find('.speech-follow:enabled','自動スクロール中')).click();
  (await find('.speech-follow','自動スクロールを再開')).click();
  await find('.confirmed-speech[data-following=true]');
  await speech('append');
  await find('.speech-row p',text(65));
  await atBottom();
  await speech('stop');
  await waitFor(()=>!list.innerText.includes(text(65)));
  await find('#action.stop','停止');
}
