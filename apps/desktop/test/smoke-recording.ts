import { join } from "node:path";
import type { Store } from "../src/storage/store";

export async function exerciseVolume(
  find: (selector:string,text?:string) => Promise<HTMLElement>,
  waitFor: (check:()=>boolean,timeoutMs?:number) => Promise<void>,
  page:string,live=false,
) {
  async function change(select:HTMLSelectElement,value:string) {
    select.value=value;
    select.dispatchEvent(new Event("change",{bubbles:true}));
    await new Promise(resolve=>setTimeout(resolve,0));
    await waitFor(()=>select.matches(":enabled") && select.value===value);
  }
  const trigger=`${page} .volume-trigger:enabled`;
  const volume='.microphone-volume:popover-open';
  const close=async()=>{
    (await find(`${volume} .volume-title button`)).click();
    await waitFor(()=>!document.querySelector(volume));
  };
  if (!live) {
    const microphone=`${page} select[name="microphone"]`;
    const device=await find(microphone) as HTMLSelectElement;
    await find(trigger);
    await change(device,"external");
    if (document.querySelector(trigger)) throw new Error("External microphone offered input volume");
    await change(device,"fixed");
    (await find(trigger)).click();
    await find(`${volume} p`,"変更できません");
    if (document.querySelector(`${volume} input`)) throw new Error("Missing volume shown as an adjustable value");
    await close();
    await change(device,"");
  }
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
}

export async function exerciseLiveCaptions(
  find: (selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor: (check:()=>boolean,timeoutMs?:number)=>Promise<void>,
  checkButton: (button:HTMLElement)=>void,
  bilingual:boolean,
) {
  const selector='.caption-language[aria-busy=false] select[name=liveCaptions]:enabled';
  async function verify(locale:string,label:string) {
    await find('.caption-language[aria-busy=false] span',label);
    const choice=await find(selector) as HTMLSelectElement;
    if (choice.value!==locale) throw new Error(`Unexpected caption selection: ${choice.value}`);
    checkButton(choice);
    checkButton(await find('.recording-dock #action.stop'));
    if (document.querySelectorAll('[role=meter][data-source]').length!==2) throw new Error('Lost input while changing captions');
    return choice;
  }
  async function select(locale:string) {
    const choice=await find(selector) as HTMLSelectElement;
    choice.value=locale;
    choice.dispatchEvent(new Event('change',{bubbles:true}));
  }
  await verify('ja-JP','日本語');
  const toggle='input[name=liveCaptionEnabled]:enabled';
  if (document.querySelector('.caption-overlay,select[name=liveCaptions] option[value=off]')) throw Error('Redundant caption control');
  (await find(toggle+':checked')).click();
  await find(toggle+':not(:checked)');
  await verify('ja-JP','日本語');
  (await find(toggle+':not(:checked)')).click();
  await find(toggle+':checked');
  await verify('ja-JP','日本語');
  if (bilingual) {
    await select('en-US');
    await verify('en-US','英語');
    await select('ja-JP');
  }
  await verify('ja-JP','日本語');
  if (document.querySelector('.live-captions')) throw Error('Duplicate captions after resume');
}

export async function exerciseInputRecovery(
  find: (selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor: (check:()=>boolean,timeoutMs?:number)=>Promise<void>,
  type: (selector:string,value:string)=>Promise<void>,
  tab: (name:string)=>Promise<void>,
  captions:typeof exerciseLiveCaptions,
  bilingual:boolean,
) {
  const wait=(ms:number)=>new Promise(resolve=>setTimeout(resolve,ms));
  function checkButton(button:HTMLElement) {
    const bounds=button.getBoundingClientRect();
    if (bounds.left<0 || bounds.right>innerWidth || bounds.top<0 || bounds.bottom>innerHeight ||
        !button.contains(document.elementFromPoint(bounds.left+bounds.width/2,bounds.top+bounds.height/2))) {
      throw new Error(`Unreachable recovery control: ${button.textContent}`);
    }
  }
  await find(".recording-dock #action.stop","停止");
  await find(".recording-dock .dock-status time");
  const title = await find("input.meeting-title:not([readonly])") as HTMLInputElement;
  await type("input.meeting-title","入力再開の確認");
  title.blur();
  if (title.value !== "入力再開の確認") throw new Error(`Unexpected recording title: ${title.value}`);
  await tab("文字起こし");
  await find(".input-recovery","マイクのみ録音中");
  await waitFor(()=>!!document.querySelector('[role=meter][data-source=mic]') && !document.querySelector('[role=meter][data-source=system]'));
  const resume=await find(".input-recovery button:enabled","Mac の音声を再開");
  checkButton(resume);
  await wait(1100);
  resume.click();
  await find(".input-restored","中断した区間があります");
  await waitFor(()=>Number(document.querySelector('[role=meter][data-source=system]')?.getAttribute('aria-valuenow'))>0,10000);
  await captions(find,waitFor,checkButton,bilingual);
  const picker=".dock-controls";
  const trigger=await find('.dock-controls[aria-busy=false]');
  const sources=await find(picker);
  if (!sources.firstElementChild?.matches('.microphone-field')) throw Error('Unexpected recording header');
  const mic=await find(`${picker} select[name=liveMicrophone]`) as HTMLSelectElement;
  const system=await find(`${picker} input[name=liveSystem]`) as HTMLInputElement;
  await find(`${picker} option[value="device:fixture"]`);
  checkButton(mic);
  checkButton(system);
  checkButton(await find(".recording-dock #action.stop"));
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
  (await find(`${picker} .volume-trigger:enabled`)).click();
  await find(`${picker} .microphone-volume:popover-open output`,"73%");
  (await find(`${picker} .volume-title button`)).click();
  await waitFor(()=>!document.querySelector(".microphone-volume:popover-open") && sources.isConnected);
    await microphone("off");
    if (document.querySelector(`${picker} .volume-trigger`)) throw new Error("Volume available while microphone off");
  await waitFor(()=>settled() && mic.value==="off" && system.disabled);
  await microphone("device:fixture");
  await toggleMac(false);
  await toggleMac(true);
  await waitFor(()=>settled() && system.checked);
  await microphone("device:");
  if (document.querySelector('.live-captions')) throw Error('Duplicate captions after input change');
  await wait(7000);
  (await find(".recording-dock #action.stop","停止")).click();
  await find('select[aria-label="文字起こしの版"] option',"ライブ初版");
  await find(".line p","こんにちは");
  await find('.line:has(.speech-source)');
  if (document.querySelector('.meeting-header .meta')?.textContent?.includes('録音') || document.querySelector('.line .correction')) throw Error('Unexpected recording count or edit button');
  await find('.line > time','00:00:');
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
  edit.value=corrected;
  (await find('#sidebar-meetings')).click();
  (await find('aside .quick-record:enabled')).click();
  await find('[role=alert]','編集内容を保存またはキャンセルしてから録音を開始してください。');
  await waitFor(()=>document.activeElement===edit);
  if (!edit.isConnected || edit.value!==corrected || document.querySelector('.recording-dock #action.stop')) {
    throw new Error('Quick recording discarded an unsaved correction');
  }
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
  console.log("PASS: interrupted Mac audio → resume → sidebar switches sources and microphone → six clips and aligned live + batch transcripts after reopen");
}

export async function exerciseCapture(
  find: (selector:string,text?:string) => Promise<HTMLElement>,
  waitFor: (check:()=>boolean,timeoutMs?:number) => Promise<void>,
) {
  const solid=!!document.querySelector('.shell[data-renderer="solid"]');
  const menu=solid ? ".capture-menu:popover-open" : ".capture-menu";
  const errors=solid ? ".meeting-preview [role=alert]" : ".window-errors [role=alert]";
  const target = ".capture-choice:enabled";
  const captions = 'section[aria-label="ライブ字幕"] p';
  async function choose(name:string) {
    (await find(target)).click();
    (await find(menu+' [role=menuitemradio]',name)).click();
    await waitFor(()=>!document.querySelector(menu));
  }
  function checkStop() {
    const stop = document.querySelector(".recording-dock #action.stop")!.getBoundingClientRect();
    if (!stop.width || stop.left < 0 || stop.right > innerWidth || stop.top < 0 || stop.bottom > innerHeight ||
      !document.elementFromPoint(stop.left + stop.width/2,stop.top + stop.height/2)?.closest(".recording-dock #action.stop") ||
      document.documentElement.scrollWidth > innerWidth) throw new Error("Inaccessible recording controls");
  }
  await find(target,"未設定");
  await choose("Mock meeting");
  await find(errors,"自動撮影を停止しました");
  if (document.querySelector(captions)) throw Error('Duplicate captions while floating');
  await choose("未設定");
  checkStop();
  await choose("Mock meeting");
  await waitFor(()=>!document.querySelector(solid ? errors : ".window-errors"));
  await find(target,"Mock meeting");
  await choose("未設定");
  await find("#action.stop","停止");
}
