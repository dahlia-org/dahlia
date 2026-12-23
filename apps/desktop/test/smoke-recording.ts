import { join } from "node:path";
import type { Store } from "../src/storage/store";

export async function exerciseRecordingSetup(
  find: (selector:string,text?:string) => Promise<HTMLElement>,
  waitFor: (check:()=>boolean,timeoutMs?:number) => Promise<void>,
  layoutOnly=false,
) {
  const source=await find('.panel-idle select[name="source"]:enabled') as HTMLSelectElement;
  const captions=await find('.panel-idle select[name="captions"]') as HTMLSelectElement;
  const record=await find(".panel-idle button.record:enabled");
  const bounds=record.getBoundingClientRect();
  if (!bounds.width || bounds.bottom>innerHeight || bounds.right>innerWidth || bounds.top<30 ||
      document.documentElement.scrollWidth>innerWidth || document.querySelector('.panel-body')!.scrollWidth>innerWidth ||
      !document.elementFromPoint(bounds.left+bounds.width/2,bounds.top+bounds.height/2)?.closest("button.record")) {
    throw new Error(`Recording setup clipped: ${bounds.bottom}/${innerHeight} ${bounds.right}/${innerWidth}`);
  }
  if (layoutOnly) return;
  async function change(select:HTMLSelectElement,value:string) {
    select.value=value;
    select.dispatchEvent(new Event("change",{bubbles:true}));
    await new Promise(resolve=>setTimeout(resolve,0));
    await waitFor(()=>select.matches(":enabled") && select.value===value);
  }
  const original=source.value;
  const language=captions.value;
  const microphone='.panel-idle select[name="microphone"]';
  const device=await find(microphone) as HTMLSelectElement;
  const trigger='.panel-idle .volume-trigger:enabled';
  const volume='.microphone-volume:popover-open';
  const close=async()=>{
    (await find(`${volume} .volume-title button`)).click();
    await waitFor(()=>!document.querySelector(volume));
  };
  await find(trigger);
  await change(device,"external");
  if (document.querySelector(trigger)) throw new Error("External microphone offered input volume");
  await change(device,"fixed");
  (await find(trigger)).click();
  await find(`${volume} p`,"変更できません");
  if (document.querySelector(`${volume} input`)) throw new Error("Missing volume shown as an adjustable value");
  await close();
  await change(device,"");
  (await find(trigger)).click();
  await find(`${volume} output`,"64%");
  async function adjust() {
    const slider=await find(`${volume} input:enabled`) as HTMLInputElement;
    Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,"value")!.set!.call(slider,"73");
    slider.dispatchEvent(new Event("input",{bubbles:true}));
    await find(`${volume} output`,"73%");
  }
  await adjust();
  await close();
  (await find(trigger)).click();
  await find(`${volume} output`,"64%");
  await adjust();
  (await find(`${volume} .apply-volume:enabled`)).click();
  await find(`${volume} [role=alert]`,"変更できません");
  await find(`${volume} output`,"56%");
  await adjust();
  (await find(`${volume} .apply-volume:enabled`)).click();
  await find(`${volume} .apply-volume:disabled[aria-busy=false]`);
  if (document.querySelector(`${volume} [role=alert]`)) throw new Error("Volume retry failed");
  const panel=await find(volume);
  if (panel.scrollWidth>panel.clientWidth+1 || panel.getBoundingClientRect().bottom>innerHeight) throw new Error("Clipped volume controls");
  await close();
  await change(source,"system");
  await waitFor(()=>!document.querySelector(microphone));
  await change(source,original);
  await find(microphone);
  await change(captions,"off");
  await change(captions,"en-US");
  await change(captions,language);
}

export async function exerciseLiveCaptions(
  find: (selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor: (check:()=>boolean,timeoutMs?:number)=>Promise<void>,
  checkButton: (button:HTMLElement)=>void,
  bilingual:boolean,
) {
  const panel=location.pathname==="/panel.html";
  const selector='.caption-language[aria-busy=false] select[name=liveCaptions]:enabled';
  async function verify(locale:string,label:string) {
    await find('.caption-language[aria-busy=false] span',label);
    const choice=await find(selector) as HTMLSelectElement;
    if (choice.value!==locale) throw new Error(`Unexpected caption selection: ${choice.value}`);
    checkButton(choice);
    checkButton(await find(panel ? 'button.record.stop' : '.recording-dock #action.stop'));
    if (document.querySelectorAll('[role=meter][data-source]').length!==2) throw new Error('Lost input while changing captions');
    return choice;
  }
  async function select(locale:string) {
    const choice=await find(selector) as HTMLSelectElement;
    choice.value=locale;
    choice.dispatchEvent(new Event('change',{bubbles:true}));
  }
  const signal=(stage:string)=>localStorage.setItem('smoke-panel',stage);
  const until=(stage:string)=>waitFor(()=>localStorage.getItem('smoke-panel')===stage,15000);
  await verify('ja-JP','日本語');
  if (!panel) (await find('.caption-overlay[aria-pressed=false]')).click();
  await find('.caption-overlay[aria-pressed=true][aria-busy=false]');
  if (panel) {
    await until('overlay-ready');
    await select('off');
  } else signal('overlay-ready');
  await verify('off','オフ');
  if (document.querySelector('.live-captions,.panel-caption-toggle,.caption-overlay')) throw new Error('Caption controls remain after disabling captions');
  if (panel) signal('captions-off');
  else {
    await until('captions-off');
    await select(bilingual ? 'en-US' : 'ja-JP');
  }
  if (bilingual) {
    await verify('en-US','英語');
    await find('.caption-overlay[aria-pressed=false]');
    if (panel) {
      await until('english-ready');
      await select('ja-JP');
    } else signal('english-ready');
  }
  await verify('ja-JP','日本語');
  await find('.caption-overlay[aria-pressed=false]');
  if (panel) await find('.live-captions p:nth-of-type(2)');
  else if (document.querySelector('.live-captions')) throw Error('Duplicate captions after resume');
}

export async function exerciseInputRecovery(
  find: (selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor: (check:()=>boolean,timeoutMs?:number)=>Promise<void>,
  type: (selector:string,value:string)=>Promise<void>,
  tab: (name:string)=>Promise<void>,
  captions:typeof exerciseLiveCaptions,
  bilingual:boolean,
) {
  const panel=location.pathname==="/panel.html";
  const wait=(ms:number)=>new Promise(resolve=>setTimeout(resolve,ms));
  async function setSource(value:string) {
    const source=await find('.panel-idle select[name="source"]:enabled') as HTMLSelectElement;
    source.value=value;
    source.dispatchEvent(new Event("change",{bubbles:true}));
    await wait(0);
    await waitFor(()=>source.matches(":enabled") && source.value===value);
  }
  function checkButton(button:HTMLElement) {
    const bounds=button.getBoundingClientRect();
    if (bounds.left<0 || bounds.right>innerWidth || bounds.top<0 || bounds.bottom>innerHeight ||
        !button.contains(document.elementFromPoint(bounds.left+bounds.width/2,bounds.top+bounds.height/2))) {
      throw new Error(`Unreachable recovery control: ${button.textContent}`);
    }
  }
  if (panel) {
    await setSource("both");
    (await find(".panel-idle button.record:enabled")).click();
  } else {
    await find(".recording-dock #action.stop","停止");
    await find(".recording-dock .dock-status time");
    const title = await find("input.meeting-title:not([readonly])") as HTMLInputElement;
    await type("input.meeting-title","入力再開の確認");
    title.blur();
    if (title.value !== "入力再開の確認") throw new Error(`Unexpected recording title: ${title.value}`);
    await tab("文字起こし");
  }
  await find(".input-recovery","マイクのみ録音中");
  await waitFor(()=>!!document.querySelector('[role=meter][data-source=mic]') && !document.querySelector('[role=meter][data-source=system]'));
  const resume=await find(".input-recovery button:enabled","Mac の音声を再開");
  checkButton(resume);
  if (panel) {
    checkButton(await find("button.record.stop"));
    await waitFor(()=>localStorage.getItem("smoke-panel")==="resume",15000);
    await wait(1100);
    resume.click();
  } else localStorage.setItem("smoke-panel","resume");
  await find(".input-restored","中断した区間があります");
  await waitFor(()=>Number(document.querySelector('[role=meter][data-source=system]')?.getAttribute('aria-valuenow'))>0,10000);
  if (panel) await find('section[aria-label="ライブ字幕"] p:nth-of-type(2)',"こんにちは");
  await captions(find,waitFor,checkButton,bilingual);
  const picker=panel ? ".input-picker:popover-open" : ".dock-controls";
  const trigger=await find(panel ? '.input-trigger[aria-busy=false]' : '.dock-controls[aria-busy=false]');
  if (panel) {
    checkButton(trigger);
    trigger.click();
  }
  const sources=await find(picker);
  if (!panel && !sources.firstElementChild?.matches('.microphone-field')) throw Error('Unexpected recording header');
  const mic=await find(`${picker} select[name=liveMicrophone]`) as HTMLSelectElement;
  const system=await find(`${picker} input[name=liveSystem]`) as HTMLInputElement;
  await find(`${picker} option[value="device:fixture"]`);
  checkButton(mic);
  checkButton(system);
  checkButton(await find(panel ? "button.record.stop" : ".recording-dock #action.stop"));
  if (sources.scrollWidth>sources.clientWidth+1 || sources.scrollHeight>sources.clientHeight+1) throw new Error("Input picker clipped");
  const settled=()=>trigger.getAttribute("aria-busy")==="false";
  async function microphone(value:string) {
    await waitFor(()=>settled() && !mic.disabled);
    mic.value=value;
    mic.dispatchEvent(new Event("change",{bubbles:true}));
    await wait(0);
    await waitFor(()=>settled() && mic.value===value && !!document.querySelector('[role=meter][data-source=mic]')===(value!=="off"));
  }
  async function toggleMac(enabled:boolean) {
    await waitFor(()=>settled() && !system.disabled);
    system.click();
    await wait(0);
    await waitFor(()=>settled() && system.checked===enabled && !!document.querySelector('[role=meter][data-source=system]')===enabled);
    if (mic.options[0]!.disabled===enabled) throw new Error("Last microphone switch not guarded");
  }
  if (panel) {
    await waitFor(()=>localStorage.getItem("smoke-panel")==="change-inputs",15000);
    await microphone("off");
    if (document.querySelector(`${picker} .volume-trigger`)) throw new Error("Volume available while microphone off");
    if (!system.disabled) throw new Error("Last Mac audio switch not guarded");
    localStorage.setItem("smoke-panel","mic-off");
    await waitFor(()=>settled() && mic.value==="device:fixture",15000);
    await find('section[aria-label="ライブ字幕"] p:first-of-type',"こんにちは");
    await toggleMac(false);
    await waitFor(()=>localStorage.getItem("smoke-panel")==="mac-off",15000);
    await toggleMac(true);
    localStorage.setItem("smoke-panel","mac-on");
    await waitFor(()=>settled() && mic.value==="device:",15000);
    (await find(`${picker} button[aria-label="閉じる"]`)).click();
    await waitFor(()=>!document.querySelector(picker));
    localStorage.setItem("smoke-panel","restored");
    await find(".recording-panel [role=status]","録音待機中");
    const setup=await find('.panel-idle select[name="source"]') as HTMLSelectElement;
    if (setup.value!=="both") throw new Error("Live changes overwrote the next recording");
    await setSource("mic");
    localStorage.setItem("smoke-panel","recovered");
  } else {
    (await find(`${picker} .volume-trigger:enabled`)).click();
    await find(`${picker} .microphone-volume:popover-open output`,"73%");
    (await find(`${picker} .volume-title button`)).click();
    await waitFor(()=>!document.querySelector(".microphone-volume:popover-open") && sources.isConnected);
    localStorage.setItem("smoke-panel","change-inputs");
    await waitFor(()=>localStorage.getItem("smoke-panel")==="mic-off",15000);
    await waitFor(()=>settled() && mic.value==="off" && system.disabled);
    await microphone("device:fixture");
    await waitFor(()=>settled() && !system.checked,20000);
    localStorage.setItem("smoke-panel","mac-off");
    await waitFor(()=>localStorage.getItem("smoke-panel")==="mac-on",15000);
    await waitFor(()=>settled() && system.checked);
    await microphone("device:");
    await waitFor(()=>localStorage.getItem("smoke-panel")==="restored",15000);
    if (document.querySelector('.live-captions')) throw Error('Duplicate captions after input change');
    await wait(7000);
    (await find(".recording-dock #action.stop","停止")).click();
    await find('select[aria-label="文字起こしの版"] option',"ライブ初版");
    await find(".line p","こんにちは");
    await find('.line:has(.speech-source)');
    if (document.querySelector('.meeting-header .meta')?.textContent?.includes('録音') || document.querySelector('.line .correction')) throw Error('Unexpected recording count or edit button');
    await find('.line > button','00:00:');
    const versions=await find('select[aria-label="文字起こしの版"]') as HTMLSelectElement;
    versions.selectedIndex=1;
    versions.dispatchEvent(new Event("change",{bubbles:true}));
    await find(".session button","この版を復元");
    versions.selectedIndex=0;
    versions.dispatchEvent(new Event("change",{bubbles:true}));
    const line=await find('.line p[tabindex="0"]',"こんにちは");
    line.dispatchEvent(new KeyboardEvent("keydown",{key:"F2",bubbles:true}));
    const edit=await find('.line textarea') as HTMLTextAreaElement;
    if (!versions.disabled) throw new Error("Version navigation can discard a correction");
    const corrected=edit.value+"（訂正済み）";
    const save=await find('.line button',"訂正を保存");
    edit.value="長".repeat(4097);
    save.click();
    await Promise.resolve();
    if (!edit.readOnly || !save.matches(":disabled") || !edit.form?.querySelector("button[type=button]:disabled")) throw new Error("Editable during save");
    await find('[role=alert]',"4,096");
    await waitFor(()=>!edit.readOnly && save.matches(":enabled"));
    edit.value=corrected;
    const notes=await find('.tabs [role="tab"]',"メモ");
    const row=edit.closest(".line")!;
    for (const layout of ["line","legacy"]) {
      row.className=layout;
      notes.focus();
      notes.dispatchEvent(new KeyboardEvent("keydown",{key:"Enter",bubbles:true}));
      await waitFor(()=>document.activeElement===edit && edit.isConnected && edit.value===corrected);
    }
    row.className="line";
    save.click();
    await find(".line p","（訂正済み）");
    await waitFor(()=>localStorage.getItem("smoke-panel")==="recovered",15000);
  }
}

export async function checkRecoveredAudio(store:Store) {
  const [meeting]=store.library.search({query:"入力再開の確認"}).items;
  if (!meeting) throw new Error("Missing input recovery meeting");
  const [recording]=store.details(meeting.id).recordings;
  if (!recording?.audio || !recording.interrupted || recording.missingTrack || recording.audioProblem || recording.failure ||
      recording.revisions.length!==3 || !recording.revisions[2]?.live ||
      !store.lines(meeting.id,recording.revisions[0]!.id).lines.some(line=>line.text.includes("（訂正済み）"))) throw new Error("Lost interrupted recording or revisions");
  const directory=store.recordings.audioDirectory(meeting.id,recording.id);
  const starts=await Promise.all(["mic","system","system-1","mic-1","system-2","mic-2"].map(async name=>{
    const audio=Bun.file(join(directory,name+".caf"));
    if (!await audio.exists() || audio.size<1000) throw new Error(`Missing ${name} audio`);
    return Number(await Bun.file(join(directory,name+".start")).text());
  }));
  const offset=(starts[2]!-Math.min(starts[0]!,starts[1]!))*1000;
  if (!(offset>3000)) throw new Error(`Missing gap before resumed audio: ${offset}`);
  if (starts.slice(3).some((start,index)=>start<=starts[index+2]!)) throw new Error("Overwritten or unordered input ranges");
  const lastMic=(starts[5]!-Math.min(...starts))*1000;
  const lastMac=(starts[4]!-Math.min(...starts))*1000;
  for (const revision of recording.revisions) {
    const {lines}=store.lines(meeting.id,revision.id);
    if (!lines.some(line=>line.source==="mic" && line.startMs!==null && line.startMs>=lastMic-150 && line.text.includes("こんにちは")) ||
        !lines.some(line=>line.source==="system" && line.startMs!==null && line.startMs>=lastMac-150 && line.text.includes("こんにちは"))) {
      throw new Error(`Missing resumed transcript: ${revision.live ? "live" : "batch"} ${offset} ${JSON.stringify(lines)}`);
    }
  }
  console.log("PASS: interrupted Mac audio → resume → both windows switch sources and microphone → six clips and aligned live + batch transcripts after reopen");
}

export async function exerciseCapture(
  find: (selector:string,text?:string) => Promise<HTMLElement>,
  waitFor: (check:()=>boolean,timeoutMs?:number) => Promise<void>,
) {
  const panel = location.pathname === "/panel.html";
  const picker = panel ? ".panel-picker" : ".capture-dialog[open]";
  const target = ".capture-target";
  const captions = 'section[aria-label="ライブ字幕"] p';
  async function choose() {
    (await find(target,"自動スクリーンショット")).click();
    const option = await find(`${picker} option`,"Mock meeting") as HTMLOptionElement;
    const select = await find(`${picker} select`) as HTMLSelectElement;
    const start = await find(`${picker} .start-capture`) as HTMLButtonElement;
    if (select.value || !start.disabled) throw new Error("A screen was preselected");
    select.value = option.value;
    select.dispatchEvent(new Event("change",{bubbles:true}));
    await waitFor(()=>!start.disabled);
    return {start,select};
  }
  function checkStop() {
    const stop = document.querySelector("button.record.stop")!.getBoundingClientRect();
    if (!stop.width || stop.left < 80 || stop.right > innerWidth || stop.top < 0 || stop.bottom > innerHeight ||
      !document.elementFromPoint(stop.left + stop.width/2,stop.top + stop.height/2)?.closest("button.record.stop") ||
      document.documentElement.scrollWidth > innerWidth) throw new Error("Inaccessible recording controls");
  }
  if (panel) {
    await find(".panel-sources","マイクのみ");
    await find(".caption-language span","日本語");
    const toggle = await find('.panel-caption-toggle[aria-label="このパネルの字幕を隠す"]');
    toggle.click();
    await waitFor(()=>!document.querySelector(captions));
    (await find('.caption-overlay[aria-pressed=false]')).click();
    await find('.caption-overlay[aria-pressed=true][aria-busy=false]');
    if (document.querySelector(captions)) throw new Error('Floating captions reopened the hidden panel preview');
    toggle.click();
    await find(captions,"こんにちは");
    const {start,select} = await choose();
    checkStop();
    (await find(`${picker} button[aria-label="一覧を更新"]`)).click();
    await waitFor(()=>start.disabled && !select.value);
    select.dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",bubbles:true}));
    await waitFor(()=>!document.querySelector(picker));
    (await choose()).start.click();
    await find(".recording-panel [role=alert]","自動撮影を停止しました");
    await find(captions,"こんにちは");
    localStorage.setItem("smoke-panel","capture-failed");
    await waitFor(()=>localStorage.getItem("smoke-panel")==="retry-capture",15000);
    (await choose()).start.click();
    await find(`${target}.capturing`,"ウィンドウ撮影を停止");
    checkStop();
    localStorage.setItem("smoke-panel","capturing");
    await find(target,"自動スクリーンショット");
    await find(captions,"こんにちは");
    localStorage.setItem("smoke-panel","capture-ended");
    return;
  }
  await waitFor(()=>localStorage.getItem("smoke-panel")==="capture-failed",20000);
  await find(".window-errors [role=alert]","自動撮影を停止しました");
  if (document.querySelector(captions)) throw Error('Duplicate captions while floating');
  const floating = '.recording-dock .caption-overlay';
  (await find(`${floating}[aria-pressed=true][aria-busy=false]`)).click();
  (await find(`${floating}[aria-pressed=false]`)).click();
  await find(`${floating}[aria-pressed=true][aria-busy=false]`);
  if (document.querySelector(captions)) throw Error('Duplicate captions after reopening overlay');
  await choose();
  (await find(`${picker} button`,"キャンセル")).click();
  await waitFor(()=>!document.querySelector(picker));
  localStorage.setItem("smoke-panel","retry-capture");
  await waitFor(()=>localStorage.getItem("smoke-panel")==="capturing",15000);
  await waitFor(()=>!document.querySelector(".window-errors"));
  (await find(`${target}.capturing`,"ウィンドウ撮影を停止")).click();
  await waitFor(()=>localStorage.getItem("smoke-panel")==="capture-ended",15000);
  await find("#action.stop","停止");
}
