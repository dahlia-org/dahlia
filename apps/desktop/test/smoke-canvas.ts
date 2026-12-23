type Find=(selector:string,text?:string)=>Promise<HTMLElement>;
type Wait=(check:()=>boolean,timeoutMs?:number)=>Promise<void>;
type Type=(selector:string,value:string)=>Promise<void>;

export async function checkCanvasWindow(find:Find,waitFor:Wait,checkWindow:(content:Element)=>Promise<void>) {
  const waiting=await find(".canvas-window .canvas-waiting","まだキャンバスがありません");
  await checkWindow(waiting.querySelector("b")!);
  localStorage.setItem("smoke-canvas","empty");
  await find(".canvas-window-title","図の表示確認");
  localStorage.setItem("smoke-canvas","renamed");
  await find(".canvas-window-title","動作確認");
  const frame=await find("iframe.canvas-viewer") as HTMLIFrameElement;
  const surface=()=>frame.contentDocument?.body.textContent ?? "";
  await waitFor(()=>surface().includes("Topic"));
  const page=frame.contentDocument!;
  await checkWindow(page.querySelector(".kumu-canvas-heading")!);
  if (frame.getBoundingClientRect().top!==0 || frame.clientHeight!==innerHeight) throw new Error("Canvas is not edge-to-edge");
  const layout=()=>page.querySelector<HTMLButtonElement>('.kumu-canvas-layout-toggle button[aria-pressed="true"]');
  const alternative=()=>page.querySelector<HTMLButtonElement>('.kumu-canvas-layout-toggle button[aria-pressed="false"]:enabled');
  await waitFor(()=>!!alternative());
  const choice=alternative()!;
  const label=choice.getAttribute("aria-label");
  if (!label || !choice.clientWidth) throw new Error("Canvas layout controls unavailable");
  choice.click();
  await waitFor(()=>layout()?.getAttribute("aria-label")===label && !!alternative());
  localStorage.setItem("smoke-canvas","ready");
  await waitFor(()=>surface().includes("Agenda"),30_000);
  if (page!==frame.contentDocument || !frame.isConnected || layout()?.getAttribute("aria-label")!==label) throw new Error("Canvas view reset");
  localStorage.setItem("smoke-canvas","updated");
  await find(".canvas-window .canvas-waiting","まだキャンバスがありません");
  localStorage.setItem("smoke-canvas","deleted");
  const next=await find("iframe.canvas-viewer") as HTMLIFrameElement;
  await waitFor(()=>!!next.contentDocument?.body.textContent?.includes("Topic"));
  localStorage.setItem("smoke-canvas","restored");
}

export async function openCanvasWindow(find:Find,type:Type,waitFor:Wait) {
  localStorage.removeItem("smoke-canvas");
  const empty=await find(".canvas-start","キャンバスを作成");
  if (empty.scrollWidth>empty.clientWidth+1) throw new Error("Canvas start overflows");
  (await find('.canvas-actions button[aria-label="別ウィンドウで開く"]')).click();
  await waitFor(()=>localStorage.getItem("smoke-canvas")==="empty",20_000);
  await type("input.meeting-title","図の表示確認");
  await waitFor(()=>localStorage.getItem("smoke-canvas")==="renamed");
  await type("input.meeting-title","動作確認");
  await find("button.row","動作確認");
}

export async function exerciseCanvasVersions(find:Find,type:Type,waitFor:Wait,tab:(name:string)=>Promise<void>,configured:boolean) {
  await waitFor(()=>localStorage.getItem("smoke-canvas")==="ready",20_000);
  (await find(".editor button","本文")).click();
  const source='textarea[aria-label="Canvas"]';
  const canvas=await find(source) as HTMLTextAreaElement;
  await type(source,canvas.value.replace("Topic","Agenda"));
  (await find(".canvas-toolbar .save:enabled","保存")).click();
  await waitFor(()=>localStorage.getItem("smoke-canvas")==="updated",20_000);
  await find(".canvas-toolbar select option:nth-child(2)");
  for (const action of ["キャンセル","キャンバスを削除"]) {
    (await find(".canvas-manage > button:enabled","キャンバスを削除")).click();
    const dialog=await find(".canvas-manage dialog[open]","動作確認");
    if (!dialog.innerText.includes("すべての版") || document.activeElement!==dialog.querySelector("button")) throw new Error("Unsafe Canvas confirmation");
    (await find(".canvas-manage dialog[open] button",action)).click();
    await waitFor(()=>!document.querySelector(".canvas-manage dialog[open]"));
  }
  await waitFor(()=>localStorage.getItem("smoke-canvas")==="deleted");
  await tab("会議情報");
  if (configured) {
    (await find('.meeting-info button','会議チャット')).click();
    const question='.composer textarea[aria-label="質問"]:enabled';
    await type(question,"図を作成しても残す下書き");
    await tab("Canvas");
    await type(".canvas-request textarea","主題からアクションへ");
    (await find(".canvas-request button.primary:enabled","チャットで作成")).click();
    const link=await find('.chat a[href^="dahlia-bun://meetings/"]',"作成した図");
    link.click();
    (await find('.chat .history-trigger:enabled')).click();
    (await find('.thread-picker [data-draft]',"図を作成しても残す下書き")).click();
    await waitFor(()=>document.querySelector<HTMLTextAreaElement>(question)?.value==="図を作成しても残す下書き");
    await type(question,"");
    await tab("Canvas");
    await find("iframe.canvas-viewer");
  } else {
    await tab("Canvas");
    (await find(".canvas-start button","図のひな形")).click();
    (await find(".canvas-toolbar .save:enabled","保存")).click();
  }
  await waitFor(()=>localStorage.getItem("smoke-canvas")==="restored",20_000);
  if (document.querySelector(".canvas-toolbar select")) throw new Error("Deleted Canvas history returned");
}
