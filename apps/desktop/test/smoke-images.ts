export async function exerciseCaptureAnalysis(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor:(check:()=>boolean,timeoutMs?:number)=>Promise<void>,
) {
  const trace=(window as Window & {smokeTrace?:(input:{step:string;captureAnalysis:true})=>Promise<void>}).smokeTrace!;
  const toggle=async(enabled:boolean)=>{
    (await find('button[aria-label="設定"]')).click();
    (await find('.settings-pages nav button','録音と文字起こし')).click();
    (await find('.settings-details button[data-page=vision]')).click();
    const checkbox=await find('.settings-pages input[name=analyzeCaptures]:enabled') as HTMLInputElement;
    if (checkbox.checked===enabled) throw new Error('Unexpected automatic analysis setting');
    checkbox.click();
    if (enabled) {
      const destination=await find('.capture-destination','test / test');
      if (destination.scrollWidth>destination.clientWidth+1) throw new Error('Clipped screenshot destination');
    }
    (await find('.settings-actions button:enabled','設定を保存')).click();
    await waitFor(()=>!document.querySelector('.settings-dialog[open]') && !!document.querySelector('#capture span')===enabled);
  };
  await toggle(true);
  await trace({step:'capture-analysis',captureAnalysis:true});
  const tile='.picture:first-child';
  (await find(`${tile} .shot-caption`,'自動解析の例')).click();
  const status=await find(`${tile} .image-status[data-complete]`,'test / test');
  if (status.scrollWidth>status.clientWidth+1) throw new Error('Screenshot controls overflow');
  const ocr=()=>document.querySelector<HTMLTextAreaElement>(`${tile} .shot-ocr textarea`)?.value;
  await waitFor(()=>!!ocr()?.includes('検証用追加文字'));
  for (const label of ['キャンセル','AI の結果を削除']) {
    (await find(`${tile} .image-status > button:enabled`,'AI の結果を削除')).click();
    (await find(`${tile} dialog[open] button`,label)).click();
    await waitFor(()=>!document.querySelector(`${tile} dialog[open]`));
  }
  await waitFor(()=>!document.querySelector(`${tile} .image-status`) && !ocr()?.includes('検証用追加文字') &&
    document.querySelector<HTMLTextAreaElement>(`${tile} textarea[name=caption]`)?.value==='');
  await toggle(false);
}

export async function exerciseImageEditor(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean,timeoutMs?:number)=>Promise<void>,
) {
  const tile=".picture:first-child";
  const stage="dialog.crop-dialog[open]";
  const dimensions=async(width:number,height:number)=>{
    await waitFor(()=>{
      const image=document.querySelector<HTMLImageElement>(`${tile} .shot img`);
      return image?.naturalWidth===width && image.naturalHeight===height;
    },20000);
  };
  const button=async(selector:string,label:string)=>{(await find(`${stage} ${selector} button:enabled`,label)).click();};
  const open=async()=>{
    (await find(`${tile} .shot-tools button[aria-label="切り抜く"]:enabled`)).click();
    await find(`${stage} .crop-selection`);
  };
  const size=(text:string)=>find(`${stage} output`,text);
  const closed=()=>waitFor(()=>!document.querySelector(stage),20000);
  const save=async()=>{await button(".crop-footer","保存"); await closed();};
  const arrow=async(handle:string,key:string,shiftKey=false)=>{
    const control=await find(`${stage} [data-handle="${handle}"]`);
    control.focus();
    control.dispatchEvent(new KeyboardEvent("keydown",{bubbles:true,cancelable:true,key,shiftKey}));
  };
  await dimensions(1600,800);
  const photo=await find(`${tile} .shot`);
  photo.dispatchEvent(new MouseEvent("contextmenu",{clientX:innerWidth-2,clientY:innerHeight-2,bubbles:true,cancelable:true}));
  const menu=await find(`${tile} .shot-menu:popover-open`);
  const bounds=menu.getBoundingClientRect();
  if (bounds.right>innerWidth || bounds.bottom>innerHeight || menu.querySelectorAll("button").length!==4) throw new Error("Offscreen image menu");
  (await find(`${tile} .shot-menu button`,"切り抜く")).click();
  await size("1600 × 800 px");
  const dialog=await find(stage);
  const area=(await find(`${stage} .crop-area`)).getBoundingClientRect();
  if (dialog.scrollWidth>dialog.clientWidth || dialog.scrollHeight>dialog.clientHeight || area.width<250 ||
      Math.abs(area.width/area.height-2)>.02 || dialog.querySelectorAll("[data-handle]").length!==5) throw new Error("Unexpected crop layout");
  await arrow("top-left","ArrowRight");
  await size("1599 × 800 px");
  await arrow("bottom-right","ArrowUp",true);
  await size("1599 × 790 px");
  await arrow("top-right","ArrowLeft",true);
  await arrow("bottom-left","ArrowUp");
  await size("1589 × 789 px");
  await button(".crop-controls","変更をリセット");
  await size("1600 × 800 px");
  dialog.dispatchEvent(new Event("cancel",{cancelable:true}));
  await closed();
  await open();
  await size("1600 × 800 px");
  (await find(`${stage} summary`,"数値で調整")).click();
  await type(`${stage} .crop-fields label:nth-child(3) input`,"0");
  await find(`${stage} [role=alert]`,"2 px");
  if (!document.querySelector(`${stage} .crop-footer button:last-child:disabled`)) throw new Error("Invalid crop can be saved");
  await type(`${stage} .crop-fields label:nth-child(3) input`,"50");
  await size("800 × 800 px");
  await arrow("move","ArrowRight",true);
  await waitFor(()=>document.querySelector<HTMLInputElement>(`${stage} .crop-fields input`)?.value==="0.625");
  await save();
  await dimensions(800,800);
  await find(`${tile} .shot-meta`,"切り抜き済み");
  (await find(`${tile} .shot-caption`)).click();
  await find(`${tile} .shot-ocr`,"文字は見つかりませんでした。");
  await open();
  await size("800 × 800 px");
  await button(".crop-controls","画像全体を使う");
  await size("1600 × 800 px");
  await button(".crop-footer","キャンセル");
  await closed();
  await dimensions(800,800);
  await open();
  await size("800 × 800 px");
  await button(".crop-controls","画像全体を使う");
  await save();
  await dimensions(1600,800);
  if (document.querySelector(`${tile} .shot-meta`)?.textContent?.includes("切り抜き済み")) throw new Error("Crop badge after restore");
}
