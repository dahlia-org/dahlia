type Find = (selector: string, text?: string) => Promise<HTMLElement>;
type Type = (selector: string, value: string) => Promise<void>;
type WaitFor = (check: () => boolean) => Promise<void>;

export async function exerciseMeetingSelection(find: Find, type: Type, waitFor: WaitFor) {
  const row = "#search-results .meeting-row button.row";
  const trigger=await find('.window-navigation button[aria-label="検索"]');
  trigger.click();
  const bar = ".meeting-selection";
  const review = "dialog.meeting-review[open]";
  const ready = `${review} .review-buttons button:last-child:enabled`;
  const choose = async (selector:string, value:string) => {
    const element = await find(selector) as HTMLSelectElement;
    const option = Array.from(element.options).find(item => item.text === value);
    if (!option) throw new Error(`Missing selection: ${value}`);
    element.value = option.value;
    element.dispatchEvent(new Event("change",{bubbles:true}));
  };
  const expectFit = (element:HTMLElement) => {
    if (!element.clientHeight || element.scrollWidth > element.clientWidth + 1 || element.getBoundingClientRect().bottom > innerHeight) {
      throw new Error(`Meeting selection layout: ${element.className}`);
    }
  };
  const apply = async (text:string) => {
    (await find(ready,text)).click();
    await waitFor(() => !document.querySelector(`${review},${bar}`));
  };
  const selectAll = async () => {
    (await find('.search-dialog button[aria-label="会議を選択"]')).click();
    (await find(`${bar} input`)).click();
    await find(bar,"2 件を選択中");
  };
  const twoRows = async () => waitFor(() => document.querySelectorAll(row).length === 2);
  await type("input#search","動作確認");
  await twoRows();
  const trace = (window as Window & {smokeTrace?:(input:{step:string;batchFixture:boolean})=>Promise<void>}).smokeTrace!;
  const selectedIndex = Array.from(document.querySelectorAll(row)).findIndex(item=>item.matches('[aria-current=true]'));
  if (selectedIndex<0) throw new Error("Missing current meeting");
  await trace({step:"enable-batch",batchFixture:true});
  await selectAll();
  (await find(`${bar} button[aria-label="一括要約"]`)).click();
  await apply("2件を要約");
  (await find('.search-close')).click();
  (await find('.summary-activity-trigger','1/2')).click();
  const panel=await find('.summary-activity:popover-open','失敗 1 件');
  await find('.summary-batch .summary-activity-link','要約を作成中');
  expectFit(panel);
  (await find('.summary-batch-action:enabled','一括要約を中止')).click();
  await find('.summary-batch [role=status]','中止済み · 0/2 件保存');
  (await find('.summary-batch summary')).click();
  (await find('.summary-batch details .summary-activity-link','Batch fixture unavailable')).click();
  await find('[role=tab][aria-selected=true]','要約');
  (await find('.summary-activity-trigger')).click();
  (await find('.summary-activity:popover-open .summary-batch-action','閉じる')).click();
  await waitFor(()=>!document.querySelector('.summary-activity-trigger'));
  await trace({step:"disable-batch",batchFixture:false});
  trigger.click();
  await twoRows();
  document.querySelectorAll<HTMLButtonElement>(row)[selectedIndex].click();
  await waitFor(()=>!document.querySelector('.search-dialog'));
  trigger.click();
  await waitFor(()=>document.querySelectorAll(row)[selectedIndex]?.matches('[aria-current=true]'));
  const first = await find(row,"動作確認");
  first.dispatchEvent(new MouseEvent("contextmenu",{bubbles:true,cancelable:true}));
  await find(`${review} .review-rows li`,"動作確認");
  if (document.querySelectorAll(`${review} li`).length !== 1) throw new Error("Incorrect context selection");
  (await find(`${review} button`,"キャンセル")).click();
  await waitFor(() => !document.querySelector(review));
  first.dispatchEvent(new KeyboardEvent("keydown",{key:"a",metaKey:true,bubbles:true,cancelable:true}));
  const toolbar = await find(bar,"2 件を選択中");
  const aside = toolbar.closest("dialog")!;
  const previous = aside.style.cssText;
  try {
    aside.style.cssText += ";width:248px;--secondary:14px";
    expectFit(toolbar);
    (await find(`${bar} button`,"整理")).click();
    await choose(`${review} select[aria-label="プロジェクト"]`,"開発");
    await find(ready,"2件を変更");
    expectFit(await find(review));
    if (document.querySelectorAll(`${review} .review-membership svg`).length !== 2) throw new Error("Missing project preview");
    await apply("2件を変更");
  } finally { aside.style.cssText = previous; }
  await selectAll();
  (await find(`${bar} button`,"整理")).click();
  await choose(`${review} select[aria-label="所属の変更方法"]`,"すべてのプロジェクトから外す");
  await find(`${review} .review-membership`,"開発");
  await apply("2件を変更");
  await selectAll();
  (await find(`${bar} button[aria-label="ゴミ箱に移動"]`)).click();
  await find(ready,"2件をゴミ箱に移動");
  (await find(`${review} button`,"キャンセル")).click();
  await find(bar,"2 件を選択中");
  (await find(`${bar} button[aria-label="ゴミ箱に移動"]`)).click();
  await apply("2件をゴミ箱に移動");
  await waitFor(() => !document.querySelector(row));
  (await find('.search-dialog button[aria-label="絞り込み"]')).click();
  (await find('#meeting-filters:popover-open .filter-categories button',"ゴミ箱")).click();
  (await find('#meeting-filters .filter-footer button',"完了")).click();
  await twoRows();
  await selectAll();
  (await find(`${bar} button`,"ゴミ箱から戻す")).click();
  await apply("2件を戻す");
  await waitFor(() => !document.querySelector(row));
  (await find('.search-dialog button[aria-label="絞り込みを解除"]')).click();
  await twoRows();
  await type("input#search","");
  (await find('.search-close')).click();
}
