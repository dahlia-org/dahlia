export async function exercisePlugins(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  step:"add"|"detached"|"remove",
) {
  const click = async (selector:string,text?:string) => (await find(selector,text)).click();
  const question = '.composer textarea[aria-label="質問"]:enabled';
  const settings = '.settings-dialog[open]';
  const page = '[data-category=plugins]:not([hidden])';
  const dialog = '.plugin-preview[open]';
  const preview = '.plugin-insertion[open]';
  const choice = '.chat-options select[aria-label="スキルを呼び出す"]';
  const entry = `${choice} optgroup option`;
  const input = await find(question) as HTMLTextAreaElement;
  const original = input.value;
  if (step === "detached") {
    await click('.composer-add:enabled');
    await find('.chat-options:popover-open');
    const select = await find(choice) as HTMLSelectElement;
    const option = await find(entry) as HTMLOptionElement;
    select.value = option.value;
    select.dispatchEvent(new Event("change",{bubbles:true}));
    await find(`${preview} pre`, "決定と期限を整理");
    await click(`${preview} button`, "下書きに追加");
    await waitFor(() => input.value.endsWith(`決定と期限を整理\n\n${original}`));
    if (!document.querySelector('.chat-attachments img')) throw new Error("Plugin dropped the attached image");
    await type(question,original);
    return;
  }
  await click('button[aria-label="設定"]');
  await click(`${settings} nav button`,"プラグイン");
  const web = `${page} .web-settings`;
  const confirmWeb = async (action:string,accept = action) => {
    await click(`${web} :is(.web-heading,.web-key-saved) > button:enabled`,action);
    await click(`${web} dialog[open] button:enabled`,accept);
  };
  if (step === "add") {
    const review='dialog[open][aria-label="AI 審査の設定"]';
    await click(`${page} .included-plugins button`,"審査の設定");
    await find(`${review} .model-field`,"AI 審査モデル");
    await find(`${review} select`);
    await click(`${review} button`,"キャンセル");
    await waitFor(()=>!document.querySelector(review) && !!document.querySelector(page));
    await click(`${page} .plugin-events summary`,"チャットでのイベント購読");
    await find(`${page} .plugin-events[open] p`,"回答の終了または停止");
    await click(`${page} .plugin-events summary`);
    await click(`${page} .plugin-pages summary`,"外部ページの確認");
    await find(`${page} .plugin-pages[open] p`,"再送する前に確認");
    await click(`${page} .plugin-pages summary`);
    await confirmWeb("Web ツールを追加","キャンセル");
    await confirmWeb("Web ツールを追加");
    await find(`${web} .web-heading small`,"ページの読み取りのみ");
    await click(`${web} [role=switch][aria-checked=false]:enabled`);
    await find(`${web} [role=switch][aria-checked=true]:enabled`);
    await click(`${web} .web-key-heading`);
    const keyInput = `${web} input[type=password]`;
    await type(keyInput,"fixture-value");
    await click(`${web} .web-key-controls button:enabled`,"保存");
    await find(`${web} .web-key-saved`,"Exa のキーを保存済み");
    await waitFor(() => (document.querySelector(keyInput) as HTMLInputElement)?.value === "");
    const card = await find(web);
    if (card.scrollWidth > card.clientWidth) throw new Error("Web controls overflow");
    await click(`${page} button:enabled`,"プラグインを追加");
    await type(`${dialog} input`,"npm:pi-auto-review");
    await click(`${dialog} .pi-save`,"内容を確認");
    await find(`${dialog} [role=alert]`,"組み込み");
    await type(`${dialog} input`,"npm:meeting-tools");
    await click(`${dialog} .pi-save`,"内容を確認");
    await click(`${dialog} summary`,"minutes");
    await find(`${dialog} pre`,"決定と期限を整理");
    if (document.querySelector(entry)) throw new Error("Previewed plugin installed before confirmation");
    await click(`${dialog} .pi-secondary`,"戻る");
    await click(`${dialog} .pi-save`,"内容を確認");
    await find(`${dialog} .plugin-resources`);
    await click(`${dialog} .pi-save:enabled`,"追加");
    await find(`${page} li`,"meeting-tools");
    await find(entry);
    await click(`${page} ul.plugin-list [role=switch][aria-checked=true]`);
    await waitFor(() => !document.querySelector(entry));
    await click(`${page} ul.plugin-list [role=switch][aria-checked=false]:enabled`);
    await find(entry);
    const section = await find(page);
    if (section.scrollWidth > section.clientWidth) throw new Error("Plugin controls overflow");
  } else {
    await find(`${web} [role=switch][aria-checked=true]:enabled`);
    await find(`${web} .web-key-heading`,"保存済み 1 件");
    await confirmWeb("取り除く");
    await find(`${web} .web-heading > button:enabled`,"Web ツールを追加");
    await click(`${web} .web-key-heading`);
    await confirmWeb("キーを削除");
    await waitFor(() => !document.querySelector(`${web} .web-key-heading`));
    await click(`${page} li > button`,"取り除く");
    await click(`${page} li dialog[open] button`,"キャンセル");
    await find(entry);
    await click(`${page} li > button`,"取り除く");
    await click(`${page} li dialog[open] button`,"取り除く");
    await find(`${page} .plugin-empty`);
    await waitFor(() => !document.querySelector(entry));
  }
  await click(`${settings} > .session button`,"閉じる");
  await waitFor(() => !document.querySelector(settings));
  if (step === "remove") return;
  input.focus();
  await type(question,"/minutes");
  await find('.chat-commands:popover-open [aria-selected=true]',"meeting-tools");
  input.dispatchEvent(new KeyboardEvent("keydown",{key:"Enter",bubbles:true,cancelable:true}));
  await find(`${preview} pre`,"決定と期限を整理");
  await click(`${preview} button`,"キャンセル");
  if (input.value !== "/minutes") throw new Error("Cancelling plugin insertion changed the draft");
  await waitFor(() => document.activeElement === input);
  await click('.chat-commands:popover-open button',"meeting-tools");
  await click(`${preview} button.primary:enabled`);
  await waitFor(() => input.value === "[meeting-tools · minutes]\n決定と期限を整理\n\n");
  await type(question,original);
}

export async function exerciseTranscriptPermission(
  find:(selector:string,text?:string)=>Promise<HTMLElement>, type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>, audio:boolean,
) {
  const click=async (selector:string,text?:string)=>(await find(selector,text)).click();
  const option=".chat-options:popover-open .transcript-permission input";
  await click(".composer-add:enabled");
  await click(`${option}:enabled:not(:checked)`);
  await click(".composer-add:enabled");
  await click(".composer .follow-transcript","今回のみ");
  await waitFor(()=>!document.querySelector(".follow-transcript") && !!document.activeElement?.matches(".composer textarea"));
  if (!audio) return;
  await click(".composer-add:enabled");
  await click(`${option}:enabled:not(:checked)`);
  await click(".composer-add:enabled");
  await type('.composer textarea[aria-label="質問"]:enabled',"確定発話の確認");
  await click(".composer button.primary:enabled","会議の内容と質問を送信");
  await find(".chat article[data-role=assistant]","発話の購読を終了しました");
  await click(".composer-add:enabled");
  await waitFor(()=>!document.querySelector(".follow-transcript") && !!document.querySelector(`${option}:not(:checked)`));
  await click(".composer-add:enabled");
  await click('.work-log[data-state=answered] .work-toggle[aria-expanded=false][aria-description="操作 6 件"]');
  for (const label of ["MCP の資料を参照","イベントの購読を開始","新しいイベントを確認","イベントの購読を停止"]) {
    await find(".chat-operation[data-state=completed] summary",label);
  }
}
