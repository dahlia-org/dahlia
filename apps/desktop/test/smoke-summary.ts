export async function exerciseSummaryExport(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor:(check:()=>boolean)=>Promise<void>,
) {
  const trigger=".summary-output > button:enabled";
  const menu=".summary-menu:popover-open";
  const open=async(label:string)=>{
    await new Promise(requestAnimationFrame);
    (await find(trigger,label)).click();
    const popup=await find(`${menu}[aria-label="${label}"]`);
    await waitFor(()=>popup.contains(document.activeElement));
    const bounds=popup.getBoundingClientRect();
    if (bounds.left<0 || bounds.right>innerWidth || bounds.top<0 || bounds.bottom>innerHeight || popup.scrollWidth>popup.clientWidth) {
      throw new Error(`Summary menu outside viewport: ${JSON.stringify(bounds)}`);
    }
    return popup;
  };
  const choose=async(label:string)=>{
    (await find(`${menu} button:enabled`,label)).click();
    await waitFor(()=>!document.querySelector(menu));
  };
  const popup=await open("コピー");
  popup.dispatchEvent(new KeyboardEvent("keydown",{key:"ArrowUp",bubbles:true}));
  if (!document.activeElement?.textContent?.includes("Slack")) throw new Error("Summary menu did not wrap");
  popup.dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",bubbles:true}));
  await waitFor(()=>!popup.matches(":popover-open") && !!document.activeElement?.textContent?.includes("コピー"));
  for (const label of ["Markdown をコピー","Google Docs 用にコピー","Slack 用にコピー"]) {
    await open("コピー");
    await choose(label);
    await find('.summary-output [role="status"]',"コピーしました");
  }
  await open("書き出し");
  await choose("Markdown で保存");
  const file=await find(".summary-file:enabled","Summary-動作確認.md");
  file.click();
  await open("書き出し");
  await choose("Obsidian で開く");
  await open("書き出し");
  await choose("保存先を解除");
  await waitFor(()=>!file.isConnected);
  await open("書き出し");
  await choose("Markdown で保存");
  await find(".summary-file:enabled","Summary-動作確認 2.md");
}

export async function exerciseSummaryImages(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
) {
  const trace=(window as Window & {smokeTrace?:(input:{step:string;summaryImages?:string[];releaseSummary?:"images"|"writing"})=>Promise<void>}).smokeTrace!;
  const canvas=document.createElement("canvas");
  canvas.width=1600;
  canvas.height=800;
  const context=canvas.getContext("2d")!;
  const summaryImages=["#232333","#dedaff"].map(color=>{
    context.fillStyle=color;
    context.fillRect(0,0,canvas.width,canvas.height);
    return canvas.toDataURL("image/jpeg").split(",")[1];
  });
  await trace({step:"summary-images",summaryImages});
  const generate=async()=>{
    (await find(".generate button:enabled","AI で生成")).click();
    const dialog=await find("dialog.summary-review[open]");
    await find(".review-buttons button:enabled","2 枚で要約を生成");
    if (dialog.scrollWidth>dialog.clientWidth || dialog.getBoundingClientRect().bottom>innerHeight ||
        dialog.querySelectorAll(".review-destinations dd").length!==2 || !dialog.innerText.includes("test / test")) throw new Error("Invalid summary review layout");
    return dialog;
  };
  const closed=()=>!document.querySelector("dialog.summary-review");
  await type(".generate input","画像を確認");
  const dialog=await generate();
  const image=await find(".review-stage img") as HTMLImageElement;
  await image.decode();
  if (image.naturalWidth!==1280 || image.naturalHeight!==640 || image.clientHeight<100) throw new Error("Invalid summary preview");
  dialog.dispatchEvent(new KeyboardEvent("keydown",{key:"ArrowRight",bubbles:true}));
  await find('.review-stage img[alt="画像 2 のプレビュー"]');
  (await find(".review-buttons button","キャンセル")).click();
  await waitFor(closed);
  if (document.querySelector<HTMLInputElement>(".generate input")?.value!=="画像を確認") throw new Error("Review lost instructions");
  await generate();
  (await find(".review-heading button","選択を解除")).click();
  await find(".review-buttons button:enabled","画像なしで生成");
  (await find(".review-heading button","すべて選択")).click();
  (await find('.review-strip input[aria-label="画像 1 を送信"]:checked')).click();
  (await find(".review-buttons button:enabled","1 枚で要約を生成")).click();
  await find('.summary-activity-trigger[aria-label="画像を解析中"]');
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await find(".home");
  (await find('.summary-activity-trigger')).click();
  const activity=await find('.summary-activity:popover-open','画像を解析中');
  await waitFor(()=>activity.contains(document.activeElement));
  const bounds=activity.getBoundingClientRect();
  if (bounds.left<0 || bounds.right>innerWidth || bounds.bottom>innerHeight || bounds.top<0 || activity.scrollWidth>activity.clientWidth) {
    throw new Error(`Invalid summary activity bounds: ${JSON.stringify(bounds)}`);
  }
  (await find('.summary-activity-link','動作確認')).click();
  await find('[role=tab][aria-selected=true]','要約');
  await waitFor(()=>!document.querySelector('.summary-activity:popover-open'));
  await trace({step:"summary-writing",releaseSummary:"images"});
  await find('.summary-activity-trigger[aria-label="要約を作成中"]');
  await trace({step:"summary-saving",releaseSummary:"writing"});
  await find(".summary h1","選択を確認");
  await waitFor(()=>!document.querySelector('.summary-activity-trigger'));
  await type(".generate input","要約の中止を確認");
  await generate();
  (await find(".review-heading button","選択を解除")).click();
  (await find(".review-buttons button:enabled","画像なしで生成")).click();
  (await find('.summary-activity-trigger[aria-label="要約を作成中"]')).click();
  (await find('.summary-activity:popover-open [aria-label="要約を中止"]:enabled')).click();
  await find('.summary-task[data-stage=stopped]','要約を中止しました');
  (await find('.summary-task [aria-label="閉じる"]')).click();
  await waitFor(()=>!document.querySelector('.summary-activity-trigger'));
  await find(".summary h1","選択を確認");
  await type(".generate input","画像を送らない");
  await generate();
  (await find(".review-heading button","選択を解除")).click();
  await waitFor(()=>document.querySelectorAll(".review-destinations dd").length===1);
  (await find(".review-buttons button:enabled","画像なしで生成")).click();
  await find(".summary h1","要約");
  await waitFor(closed);
  const selectVersion=async(number:number,heading:string)=>{
    const history=await find(".summary-history select:enabled") as HTMLSelectElement;
    if (history.options.length!==3 || !history.selectedOptions[0]?.text.includes("現在")) throw new Error("Unexpected summary history");
    history.selectedIndex=3-number;
    history.dispatchEvent(new Event("change",{bubbles:true}));
    await find(".summary h1",heading);
    await find(".summary-edits","閲覧専用");
    if (document.querySelector(".editor .generate")) throw new Error("Past summaries must not generate");
  };
  const adopt=async(number:number)=>{
    (await find(".summary-edits button:enabled","この版を現在の版にする")).click();
    await waitFor(()=>{
      const history=document.querySelector<HTMLSelectElement>(".summary-history select:enabled");
      return history?.options.length===3 && history.selectedIndex===3-number && !history.value &&
        !!history.selectedOptions[0]?.text.includes(`第${number}版 · 現在`) && !document.querySelector(".summary-edits .adopt");
    });
  };
  await selectVersion(2,"選択を確認");
  (await find(".summary-output > button:enabled","書き出し")).click();
  const exports=await find(".summary-menu:popover-open","Markdown で保存");
  if (exports.innerText.includes("Google") || document.querySelector(".summary-file")) throw new Error("Wrong export scope for a historical summary");
  exports.hidePopover();
  const heading=await find(".summary h1");
  const top=heading.getBoundingClientRect().top;
  const info=await find(".summary-model","test");
  info.click();
  const panel=await find(".summary-origin:popover-open","説明を使用：1 枚");
  if (!panel.innerText.includes("要求モデル") || !panel.innerText.includes("実行モデル") ||
      panel.getBoundingClientRect().right>innerWidth || top!==heading.getBoundingClientRect().top) throw new Error("Invalid generation details");
  info.click();
  await waitFor(()=>!panel.matches(":popover-open"));
  await adopt(2);
  await selectVersion(3,"要約");
  await adopt(3);
}
