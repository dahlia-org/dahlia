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
  const trace=(window as Window & {smokeTrace?:(input:{step:string;summaryImages?:string[];releaseSummary?:"writing"})=>Promise<void>}).smokeTrace!;
  const canvas=document.createElement("canvas");
  canvas.width=1600;
  canvas.height=800;
  const context=canvas.getContext("2d")!;
  const summaryImages=["#232333","#dedaff"].map(color=>{
    context.fillStyle=color;
    context.fillRect(0,0,canvas.width,canvas.height);
    context.fillStyle=color==="#232333" ? "white" : "black";
    context.font="bold 100px sans-serif";
    // Keep the left half blank for the crop test.
    context.fillText("DAHLIA",950,200);
    return canvas.toDataURL("image/jpeg").split(",")[1];
  });
  await trace({step:"summary-images",summaryImages});
  const submit=async()=>(await find(".generate button:enabled,dialog[open] .editor-dialog-actions .primary:enabled","AI で生成")).click();
  const generate=async()=>{
    await submit();
    await find('.summary-activity-trigger[aria-label="要約を作成中"]');
    if (document.querySelector("dialog.summary-review")) throw new Error("Unexpected image upload review");
  };
  const compose=async(prompt:string)=>{
    if (document.querySelector(".generate input")) return type(".generate input",prompt);
    (await find(".summary-tools .regenerate:enabled","再生成")).click();
    await type('dialog[open][aria-label="要約を再生成"] textarea',prompt);
  };
  await compose("画像を確認");
  await generate();
  window.dispatchEvent(new KeyboardEvent('keydown',{key:'0',ctrlKey:true,cancelable:true}));
  await find(".home");
  (await find('.summary-activity-trigger')).click();
  const activity=await find('.summary-activity:popover-open','要約を作成中');
  await waitFor(()=>activity.contains(document.activeElement));
  const bounds=activity.getBoundingClientRect();
  if (bounds.left<0 || bounds.right>innerWidth || bounds.bottom>innerHeight || bounds.top<0 || activity.scrollWidth>activity.clientWidth) {
    throw new Error(`Invalid summary activity bounds: ${JSON.stringify(bounds)}`);
  }
  (await find('.summary-activity-link','動作確認')).click();
  await find('[role=tab][aria-selected=true]','要約');
  await waitFor(()=>!document.querySelector('.summary-activity:popover-open'));
  await trace({step:"summary-saving",releaseSummary:"writing"});
  await find(".summary h1","選択を確認");
  await waitFor(()=>!document.querySelector('.summary-activity-trigger'));
  await compose("要約の中止を確認");
  await generate();
  (await find('.summary-activity-trigger[aria-label="要約を作成中"]')).click();
  (await find('.summary-activity:popover-open [aria-label="要約を中止"]:enabled')).click();
  await find('.summary-task[data-stage=stopped]','要約を中止しました');
  (await find('.summary-task [aria-label="閉じる"]')).click();
  await waitFor(()=>!document.querySelector('.summary-activity-trigger'));
  await find(".summary h1","選択を確認");
  await compose("画像を送らない");
  await submit();
  await find(".summary h1","要約");
  const selectVersion=async(number:number,heading:string)=>{
    const history=await find(".summary-history select:enabled") as HTMLSelectElement;
    if (history.options.length!==3 || !history.selectedOptions[0]?.text.includes("現在")) throw new Error("Unexpected summary history");
    history.selectedIndex=3-number;
    history.dispatchEvent(new Event("change",{bubbles:true}));
    await find(".summary h1",heading);
    await find(".summary-output .adopt");
    if (document.querySelector(".editor .generate,.summary-tools .regenerate")) throw new Error("Past summaries must not generate");
  };
  const adopt=async(number:number)=>{
    (await find(".summary-output .adopt:enabled","この版を現在の版にする")).click();
    await waitFor(()=>{
      const history=document.querySelector<HTMLSelectElement>(".summary-history select:enabled");
      return history?.options.length===3 && history.selectedIndex===3-number && !history.value &&
        !!history.selectedOptions[0]?.text.includes(`第${number}版 · 現在`) && !document.querySelector(".summary-output .adopt");
    });
  };
  await selectVersion(2,"選択を確認");
  (await find(".summary-output > button:enabled","書き出し")).click();
  const exports=await find(".summary-menu:popover-open","Markdown で保存");
  if (!exports.innerText.includes("Google Drive に保存") || exports.innerText.includes("Google ドキュメントに書き出す") || document.querySelector(".summary-file")) throw new Error("Wrong export scope for a historical summary");
  exports.hidePopover();
  const heading=await find(".summary h1");
  const top=heading.getBoundingClientRect().top;
  const info=await find(".summary-model","test");
  info.click();
  const panel=await find(".summary-origin:popover-open","実行モデル");
  if (!panel.innerText.includes("要求モデル") || !panel.innerText.includes("実行モデル") ||
      panel.getBoundingClientRect().right>innerWidth || top!==heading.getBoundingClientRect().top) throw new Error("Invalid generation details");
  info.click();
  await waitFor(()=>!panel.matches(":popover-open"));
  await adopt(2);
  await selectVersion(3,"要約");
  await adopt(3);
}
