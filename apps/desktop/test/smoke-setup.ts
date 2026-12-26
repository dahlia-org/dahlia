export async function exerciseSetup(
  find: (selector: string, text?: string) => Promise<HTMLElement>,
  waitFor: (check: () => boolean) => Promise<void>,
  type: (selector: string, value: string) => Promise<void>,
) {
  const guide = "dialog.setup-guide[open]";
  const current = `${guide} [data-category]`;
  const next = `${guide} .setup-next:enabled`;
  const choose = async (name: string, value: string) => {
    const control = await find(`${current} select[name=${name}]:enabled`) as HTMLSelectElement;
    control.value = value;
    control.dispatchEvent(new Event("change", {bubbles:true}));
    await waitFor(()=>control.value === value);
  };
  const check = async (step: string, focus = "#setup-title") => {
    const page = await find(`${current}[data-category=${step}]`);
    const dialog = await find(guide);
    const advance = await find(next);
    if (!page.clientHeight || page.scrollWidth > page.clientWidth || dialog.scrollWidth > dialog.clientWidth ||
      dialog.scrollHeight > dialog.clientHeight || document.activeElement !== page.querySelector(focus)) {
      throw new Error(`Guide layout or focus: ${step} ${page.scrollWidth}/${page.clientWidth} ${dialog.scrollHeight}/${dialog.clientHeight} ${document.activeElement?.id}`);
    }
    dialog.style.width = "360px";
    dialog.style.height = "440px";
    const bounds = advance.getBoundingClientRect();
    if (page.clientHeight < 100 || page.scrollWidth > page.clientWidth + 1 || dialog.scrollHeight > dialog.clientHeight + 1 ||
        dialog.scrollWidth > dialog.clientWidth + 1 || !advance.contains(document.elementFromPoint(bounds.x + 10, bounds.y + 10))) {
      throw new Error(`Small guide: ${step} ${page.scrollWidth}/${page.clientWidth}, ${page.clientHeight}, ${dialog.scrollHeight}/${dialog.clientHeight}`);
    }
    dialog.style.removeProperty("width");
    dialog.style.removeProperty("height");
  };
  (await find(".dashboard-setup .setup-entry", "初期設定ガイド")).click();
  await check("recording");
  const originalSource = (await find(`${current} select[name=source]`) as HTMLSelectElement).value;
  await choose("source", "mic");
  await choose("appLanguage", "en");
  (await find(next)).click();
  await find(`${current} h2`, "Recording permissions");
  await find(`${current} .access-guide[aria-busy=false] [data-required=true] [data-permission=microphone]`);
  if (document.querySelector(`${current} [data-required=true] [data-permission=systemAudio]`)) throw new Error("Wrong guide permissions");
  await check("permissions");
  (await find(`${guide} .setup-top button:enabled`)).click();
  await waitFor(()=>!document.querySelector(guide));
  const unrelatedKey = `setup-guide:${crypto.randomUUID()}`;
  localStorage.setItem(unrelatedKey,"permissions");
  const key = `setup-guide:${document.documentElement.dataset.smokeWorkspace}`;
  if (localStorage.getItem(key)!=="permissions") throw new Error("Setup progress not persisted");
  (await find(".dashboard-setup .setup-entry", "Resume setup")).click();
  await check("permissions");
  (await find(next)).click();
  await check("providers");
  const list=`${current} .ai-accounts`;
  await find(`${list} .ai-identity`,"accounts.cloud.databricks.com");
  (await find(`${list} .ai-more:enabled`)).click();
  (await find(`${list} .ai-menu:popover-open button`,"Rename workspace")).click();
  const rename=`${list} .ai-add[open] input[placeholder=accounts]`;
  await type(rename,"Discard");
  (await find(`${list} .ai-add[open] button[aria-label=Close]`)).click();
  await waitFor(()=>!document.querySelector(`${list} .ai-add input`));
  (await find(`${list} .ai-more:enabled`)).click();
  (await find(`${list} .ai-menu:popover-open button`,"Rename workspace")).click();
  if ((await find(rename) as HTMLInputElement).value) throw Error("Cancelled workspace name persisted");
  await type(rename,"Project A");
  (await find(`${list} .ai-add[open] button.primary:enabled`,"Save")).click();
  await find(`${list} .ai-identity strong`,"Project A");
  (await find(`${list} .ai-more:enabled`)).click();
  (await find(`${list} .ai-menu:popover-open button.disconnect`)).click();
  (await find(`${list} .ai-confirm[open] button`,"Cancel")).click();
  (await find(`${list} .ai-heading button.primary:enabled`)).click();
  const picker=`${list} .ai-add[open]`;
  await find(picker,"ChatGPT Subscription");
  await find(picker,"Claude Subscription");
  (await find(`${picker} .ai-row`,"Databricks")).click();
  await type(`${picker} input`,"accounts.cloud.databricks.com");
  if ((await find(`${picker} input[placeholder=accounts]`) as HTMLInputElement).value) throw Error("Workspace name leaked into login");
  (await find(`${picker} button.primary:enabled`)).click();
  await find(`${picker} [role=alert]`,"Already added");
  (await find(`${picker} button[aria-label=Close]:enabled`)).click();
  (await find(`${current} details:not([open]) > summary`,"Advanced settings")).click();
  await find(`${current} #harness-title`, "Pi SDK");
  const binary = await find(`${current} #harness-binary:enabled`);
  if (binary.clientWidth < binary.parentElement!.clientWidth - 4) throw new Error("Provider path input is cramped");
  if (document.querySelector(`${current} .harness-nav`)) throw new Error("Unexpected harness picker");
  await find(`${current} .harness-managed input[role=switch]:enabled`);
  await find(`${current} #harness-binary[placeholder=pi]:enabled`);
  binary.focus();
  await check("providers", "#harness-binary");
  (await find(next)).click();
  await check("calendar");
  (await find(next, "Set up later")).click();
  await check("review");
  (await find(`${guide} .setup-review button`, "Audio & language")).click();
  await check("recording");
  if ((await find(`${current} select[name=source]`) as HTMLSelectElement).value !== "mic") throw new Error("Setup did not save");
  await choose("source", originalSource);
  await choose("appLanguage", "ja");
  (await find(next)).click();
  await find(`${current} h2`, "録音に必要なアクセス権");
  (await find(`${guide} .setup-steps button[aria-label=設定の確認]:enabled`)).click();
  await find(`${guide} .setup-review button`, originalSource === "mic" ? "マイクのみ" : "マイクと Mac の音声");
  (await find(next, "完了")).click();
  await waitFor(()=>!document.querySelector(guide) && localStorage.getItem(key) === "done");
  if (document.querySelector(".dashboard-setup .setup-entry")) throw new Error("Guide not dismissed");
  if (localStorage.getItem(unrelatedKey)!=="permissions") throw new Error("Changed another workspace's setup progress");
  localStorage.removeItem(unrelatedKey);
  (await find('button[aria-label="設定"]')).click();
  await find(".settings-dialog .guide-link:enabled", "初期設定ガイド");
  const search = '.settings-dialog input[type=search]';
  await type(search, "guide setup");
  await find(".guide-result button:enabled", "初期設定ガイド");
  (await find(search)).dispatchEvent(new KeyboardEvent("keydown", {key:"Enter", bubbles:true, cancelable:true}));
  await check("recording");
  await choose("source", "system");
  (await find(`${guide} .setup-actions button`, "ガイドを終了")).click();
  await waitFor(()=>!document.querySelector(guide) && localStorage.getItem(key) === "done");
  (await find('button[aria-label="設定"]')).click();
  await find('.settings-dialog [data-category=general]:not([hidden])');
  (await find('.settings-pages nav button[data-page=recording]')).click();
  const saved = await find('.settings-dialog [data-category=recording] select[name=source]') as HTMLSelectElement;
  if (saved.value !== "system") throw new Error("Guide did not save the source change");
  saved.value = originalSource;
  saved.dispatchEvent(new Event("change", {bubbles:true}));
  (await find('.settings-dialog .processing-grid button[data-page=subtitles]')).click();
  await find('.settings-dialog [data-category=subtitles]:not([hidden])');
  (await find('.settings-dialog .session button', '閉じる')).click();
  await waitFor(()=>!document.querySelector('dialog[open]'));
  (await find('button[aria-label="設定"]')).click();
  await find('.settings-dialog [data-category=recording]:not([hidden])');
  (await find('.settings-dialog .session button', '閉じる')).click();
  await waitFor(()=>!document.querySelector('dialog[open]'));
}
