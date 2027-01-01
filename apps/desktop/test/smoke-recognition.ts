export async function exerciseRecognition(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  type:(selector:string,value:string)=>Promise<void>,
  waitFor:(check:()=>boolean)=>Promise<void>,
  english:boolean,
) {
  const group='.settings-pages section:not([hidden]) .recognition-language';
  const fixed=`${group} select`;
  const editor=`${group} .recognition-editor`;
  const heading=await find(`${group} .recognition-heading`,english ? "Recognition languages" : "認識言語の候補");
  heading.click();
  const toggle=(code:string,enabled:boolean)=>find(`${editor} [data-language="${code}"][aria-pressed="${enabled}"]`);
  const auto=await find(`${group} input[type=checkbox]`) as HTMLInputElement;
  const field=await find(fixed) as HTMLSelectElement;
  await toggle("en",true);
  await toggle("ja",true);
  if (auto.checked || field.value!=="ja-JP" || field.querySelector('[value="fr-FR"]')) throw new Error("Unexpected recognition defaults");
  auto.click();
  await waitFor(()=>auto.checked);
  await find(`${group} small`,english ? "Available for detection" : "自動判定で使う言語");
  if (english) {
    (await toggle("en",true)).click();
    await find(`${editor} [data-language=ja]:disabled`);
    (await find(`${editor} .recognition-range button`,"All supported languages")).click();
    await find(`${fixed} option[value="fr-FR"]`);
    (await find(`${editor} .recognition-range button`,"Selected languages")).click();
    (await toggle("en",false)).click();
    await toggle("en",true);
    auto.click();
    await waitFor(()=>!auto.checked && !field.querySelector('[value="fr-FR"]'));
    return;
  }
  await find(`${fixed} option[value="en-GB"]`);
  const search=`${editor} input[type=search]`;
  await type(search,"ＩＴ-ＩＴ");
  const italian=await toggle("it",false);
  if (document.querySelectorAll(`${editor} [data-language]`).length!==1 || italian.scrollWidth>italian.clientWidth+1) throw new Error("Recognition search or layout");
  italian.click();
  await find(`${fixed} option[value="it-IT"]`);
  const input=await find(search) as HTMLInputElement;
  input.dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",cancelable:true,bubbles:true}));
  await waitFor(()=>input.value==="" && document.activeElement===input);
  field.value="it-IT";
  field.dispatchEvent(new Event("change",{bubbles:true}));
  (await find(`${editor} .recognition-footer button`,"日本語と英語に戻す")).click();
  await find(`${group} small`,"候補外");
  if (String(field.value)!=="it-IT") throw new Error("Fixed language was lost");
  field.value="ja-JP";
  field.dispatchEvent(new Event("change",{bubbles:true}));
  (await toggle("fr",false)).click();
  (await find(`${editor} .recognition-range button`,"すべての対応言語")).click();
  await find(`${fixed} option[value="it-IT"]`);
  (await find(`${editor} .recognition-range button`,"選んだ言語")).click();
  await toggle("fr",true);
  auto.click();
  await waitFor(()=>!auto.checked);
  await find(`${fixed} option[value="fr-CA"]`);
  if (field.querySelector('[value="it-IT"]')) throw new Error("All languages leaked into selection");
  const panel=await find(editor);
  if (panel.scrollWidth>panel.clientWidth+1) {
    const bounds=panel.getBoundingClientRect();
    const overflow=[...panel.children].filter(child=>child.getBoundingClientRect().right>bounds.right+1).map(child=>child.className);
    throw new Error(`Language editor overflow: ${panel.scrollWidth}/${panel.clientWidth} ${overflow.join()}`);
  }
  (await find(search)).dispatchEvent(new KeyboardEvent("keydown",{key:"Escape",cancelable:true,bubbles:true}));
  await waitFor(()=>!document.querySelector(editor) && document.activeElement===heading);
}
