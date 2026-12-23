type Find = (selector: string, text?: string) => Promise<HTMLElement>;
type Type = (selector: string, value: string) => Promise<void>;
type WaitFor = (check: () => boolean) => Promise<void>;

export async function exerciseFilters(find: Find, type: Type, waitFor: WaitFor, english = false) {
  (await find('.window-navigation button:nth-child(2)')).click();
  const field = await find("input#search") as HTMLInputElement;
  const popup = "#meeting-filters:popover-open";
  const click = async (selector: string, text?: string) => (await find(selector, text)).click();
  const press = (target: HTMLElement, key: string, extra: KeyboardEventInit = {}) =>
    target.dispatchEvent(new KeyboardEvent("keydown", {key, bubbles: true, cancelable: true, ...extra}));
  await click(".filter-trigger");
  const panel = await find(popup, english ? "Filter meetings" : "会議を絞り込む");
  await click(`${popup} .date-presets button`, english ? "Last 7 days" : "過去7日間");
  await click(`${popup} .facet-options button`, "開発");
  await find(".filter-tag .project-mark[data-symbol=science]");
  await find(".filter-tag", english ? "Last 7 days" : "過去7日間");
  const box = panel.getBoundingClientRect();
  if (box.bottom > innerHeight || box.right > innerWidth || box.left < 0 ||
      panel.scrollWidth > panel.clientWidth + 1 || panel.querySelectorAll("input[type=date]").length !== 2 ||
      [...panel.querySelectorAll<HTMLInputElement>("input[type=date]")].some(input => !input.value)) throw new Error("Filter panel layout or dates");
  press(await find(`${popup} .facet-options button`), "Escape");
  await waitFor(() => !document.querySelector(popup) && document.activeElement === field);
  await click(".filter-tag", "開発");
  await waitFor(() => document.querySelectorAll(".filter-tag").length === 1);
  await click(".filter-tag");
  await waitFor(() => !document.querySelector(".active-filters"));
  await type("input#search", "project:開発");
  press(field, "Enter", {isComposing: true});
  if (document.querySelector(".filter-tag")) throw new Error("IME consumed a project while composing");
  press(field, "Enter");
  await find(".filter-tag", "開発");
  await waitFor(() => !field.value);
  await type("input#search", "動作 after:2024-02-29 before:2024-03-04 ");
  await waitFor(() => field.value === "動作" && document.querySelectorAll(".filter-tag").length === 2);
  if (document.querySelector('.search-dialog [data-scope="projects"]')) throw new Error("Unexpected unfiltered projects");
  await click(".clear-filters");
  await waitFor(() => !document.querySelector(".active-filters") && document.activeElement === field && field.value === "動作");
  await type("input#search", "");
  await click('.search-close');
}

export async function exerciseTagSearch(find: Find, type: Type, waitFor: WaitFor, tab: (name: string) => Promise<void>) {
  const popup = "#meeting-filters:popover-open";
  await tab("メモ");
  (await find('.window-navigation button[aria-label="検索"]')).click();
  let field = await find("input#search") as HTMLInputElement;
  await type("input#search", 'tag:"Ｄｅｓｉｇｎ"');
  await find(".filter-tag", "Design");
  (await find(".filter-trigger")).click();
  await find(`${popup} .facet-options button[aria-pressed=true]`, "Design");
  await type(`${popup} input[type=search]`, "絞込");
  (await find(`${popup} .facet-options button`, "絞込テスト")).click();
  (await find(`${popup} .filter-footer button`)).click();
  await waitFor(() => document.querySelectorAll(".filter-tag").length === 2 && document.activeElement === field);
  await type("input#search", "企画案");
  await find("#search-results .meeting-row mark", "企画案");
  if (document.querySelector('.search-dialog [data-scope="chats"], .search-dialog [data-scope="projects"]')) throw new Error("Tag filter exposed unrelated results");
  await find('[role=tab][aria-selected=true]', "メモ");
  field.focus();
  if (field.dispatchEvent(new KeyboardEvent("keydown", {key: "1", metaKey: true, cancelable: true, bubbles: true}))) {
    throw new Error("Search did not handle the result shortcut");
  }
  await find('[role=tab][aria-selected=true]', "会議情報");
  await tab("要約");
  (await find('.window-navigation button[aria-label="検索"]')).click();
  field=await find('input#search') as HTMLInputElement;
  const edit = async (value: string) => {
    const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, "value")!.set!;
    setter.call(field, value);
    field.dispatchEvent(new Event("input", {bubbles: true}));
    await new Promise(requestAnimationFrame);
  };
  const enter = () => field.dispatchEvent(new KeyboardEvent("keydown", {key: "Enter", cancelable: true, bubbles: true}));
  field.focus();
  await edit("企画案の");
  enter();
  await edit("存在しない検索結果");
  await find('#search-results[aria-busy=false]');
  await find('[role=tab][aria-selected=true]', "要約");
  await edit("企画案の比較");
  if (document.querySelector("#search-results .meeting-row")) throw new Error("Expected pending search");
  enter();
  await find('[role=tab][aria-selected=true]', "会議情報");
  (await find('.window-navigation button[aria-label="検索"]')).click();
  (await find(".clear-filters")).click();
  await type("input#search", "");
  (await find('.search-close')).click();
}

export async function exerciseProjectSearch(find: Find, type: Type, waitFor: WaitFor, english = false) {
  const key = (target: HTMLElement, key: string) => target.dispatchEvent(new KeyboardEvent("keydown", {key, bubbles: true, cancelable: true}));
  const trigger=await find('.window-navigation button:nth-child(2)');
  trigger.click();
  await type("input#search", "開発");
  const group = await find(".search-dialog .search-scopes", english ? "Images" : "画像");
  const scopes = [...group.querySelectorAll("button")];
  const modal = group.closest("dialog")!;
  const previous = modal.style.cssText;
  try {
    modal.style.cssText += ";width:360px;--secondary:14px";
    if (scopes.length !== 4 || group.scrollWidth > group.clientWidth + 1 ||
        [...group.querySelectorAll<HTMLElement>("button,bdi")].some(element =>
          element.scrollWidth > element.clientWidth + 1 || !element.clientHeight)) throw new Error("Search scope layout");
  } finally {
    modal.style.cssText = previous;
  }
  const projects = await find('.search-dialog [data-scope="projects"]', english ? "Project" : "プロジェクト");
  projects.click();
  await find(".project-results mark", "開発");
  if (!english) {
    const chats = await find('.search-dialog [data-scope="chats"]');
    chats.focus();
    key(chats, "ArrowRight");
    const images = await find('.search-dialog [data-scope="images"][aria-pressed=true]');
    if (document.activeElement !== images) throw new Error("Search scope focus");
    await find(".notice", "画像の説明や認識した文字");
    key(images, "ArrowRight");
    await find('.search-dialog [data-scope="projects"][aria-pressed=true]');
    key(projects, "Escape");
    await waitFor(() => document.activeElement?.id === "search");
    (await find('.search-close')).click();
    await waitFor(() => !document.querySelector('.search-dialog'));
    trigger.click();
    await find('.project-results mark', "開発");
    const field = await find("input#search") as HTMLInputElement;
    if (field.value !== "開発" || document.activeElement !== field) throw new Error("Search location lost");
    key(field, "Enter");
    await find('.library header h2', "開発");
    await waitFor(()=>!document.querySelector('.search-dialog'));
    (await find('.window-navigation button[aria-label="戻る"]:enabled')).click();
    await find('.home');
    trigger.click();
  }
  await type("input#search", "");
  await waitFor(() => !document.querySelector(".search-dialog .search-scopes"));
  (await find('.search-close')).click();
}

export async function exerciseImageSearch(find: Find, type: Type, waitFor: WaitFor) {
  const labels = ["資料Ａ 経過", "資料Ｂ 経過"];
  for (const [index, label] of labels.entries()) {
    const tile = `.picture:nth-child(${index + 1})`;
    if (!document.querySelector(`${tile} .shot-description`)) (await find(`${tile} .shot-caption`)).click();
    await type(`${tile} textarea[name=caption]`, label);
    (await find(`${tile} .shot-description .actions button:enabled`, "保存")).click();
    await waitFor(() => !document.querySelector(`${tile} .shot-description[data-unsaved]`));
    (await find(`${tile} .shot-collapse`)).click();
    await find(`${tile} .shot-caption`, label);
  }
  const trigger=await find('.window-navigation button[aria-label="検索"]');
  trigger.click();
  await type("input#search", "資料 経過");
  await find('.search-dialog [data-scope="images"] span', "2");
  (await find('.search-dialog [data-scope="images"]')).click();
  await find('.image-results mark', "資料");
  const focused = async (index: number) => {
    await waitFor(()=>!document.querySelector('.search-dialog'));
    const tile = `.picture:nth-child(${index + 1})`;
    await find(`${tile}[data-expanded=true] .shot`);
    await waitFor(() => !!document.activeElement?.matches(`${tile} .shot`));
    const caption = await find(`${tile} textarea[name=caption]`);
    caption.focus();
    await new Promise(resolve=>requestAnimationFrame(()=>requestAnimationFrame(resolve)));
    if (document.activeElement !== caption) throw new Error("Image navigation took focus back from the caption");
  };
  for (const [index, label] of labels.entries()) {
    if(index) trigger.click();
    (await find('.image-results .row', label)).click();
    await focused(index);
  }
  (await find('.window-navigation button[aria-label="戻る"]:enabled')).click();
  await focused(0);
  (await find('.window-navigation button[aria-label="進む"]:enabled')).click();
  await focused(1);
  trigger.click();
  await type("input#search", "");
  (await find('.search-close')).click();
}
