type Find = (selector:string,text?:string)=>Promise<HTMLElement>;
type Wait = (check:()=>boolean,timeoutMs?:number)=>Promise<void>;

export async function exerciseMcpPage(find:Find,waitFor:Wait,type:(selector:string,value:string)=>Promise<void>) {
  const click=async (selector:string,text?:string)=>(await find(selector,text)).click();
  const tools=".composer .chat-options:popover-open";
  await click('.composer-add:enabled');
  await click(`${tools} button.service-start:enabled`);
  const drive=await find(`${tools} option`,"system.ai.google_drive") as HTMLOptionElement;
  const list=drive.closest("select")!;
  list.value=drive.value;
  list.dispatchEvent(new Event("change",{bubbles:true}));
  await find(`${tools} small`,"回答が終わると購読は停止");
  await click('.composer-add:enabled');
  await find('.composer .service-grant','system.ai.google_drive');
  await type('.composer textarea[aria-label="質問"]:enabled',"外部ページの確認を試す");
  await click(".composer button.primary:enabled","会議の内容と質問を送信");
  await find(".tool-review dd","login.example");
  await find(".tool-review dd","fixture.cloud.databricks.com");
  await find(".tool-review .mcp-message","このページは開かない");
  await click(".tool-review button","キャンセル");
  await find(".tool-review .mcp-message","サービスの利用を確認");
  await click(".tool-review .review-size");
  const url=await find(".review-expanded[open] .mcp-address","https://login.example/allow?step=");
  if (!url.textContent?.endsWith("x".repeat(350)) || url.scrollWidth>url.clientWidth+1) throw new Error("MCP URL clipped");
  await click(".review-expanded button","ブラウザで開く");
  await find(".tool-review strong","ブラウザでの操作は完了しましたか？");
  await click(".tool-review button","完了して再送");
  await find(".chat article[data-role=assistant]","ページの確認が完了しました");
  await waitFor(()=>!document.querySelector(".tool-review,.composer .service-grant"));
}

export async function checkGatewaySettings(find:Find, waitFor:Wait, hasServices:boolean, change=false) {
  const gateway='.settings-dialog[open] [data-category=connectors]:not([hidden]) [data-setting="connectors.services"]';
  const field=await find(gateway);
  await waitFor(()=>document.activeElement===field);
  if (!hasServices) await find('[data-category=connectors] button:enabled','AI アカウントを開く');
  if (change) {
    (await find(`${gateway} details summary`,'fixture.cloud.databricks.com')).click();
    const drive=await find(`${gateway} details label`,'system.ai.google_drive');
    const checkbox=drive.querySelector<HTMLInputElement>('input[type=checkbox]')!;
    if (!checkbox.checked) throw new Error('Drive was not enabled');
    checkbox.click();
    await find('.composer .service-picker [role=alert]','選択した接続が無効');
    await find('.composer .service-grant','接続の確認が必要');
    await find('.composer button.primary:disabled','質問を送信');
    const restored=await find(`${gateway} details label`,'system.ai.google_drive');
    const restore=restored.querySelector<HTMLInputElement>('input[type=checkbox]')!;
    await waitFor(()=>!restore.checked && !restore.disabled);
    restore.click();
    await waitFor(()=>restore.checked && !restore.disabled);
    if (!restore.isConnected || !restore.closest("details[open]")) throw new Error("Service list closed during save");
    await find('.composer .service-picker[aria-busy=false] option','system.ai.google_drive');
  }
  (await find('.settings-dialog button','閉じる')).click();
  await waitFor(()=>!document.querySelector('.settings-dialog[open]'));
}

export async function openServices(find:Find, waitFor:Wait, hasServices:boolean, select:boolean) {
  const tools='.composer .chat-options:popover-open';
  (await find('.composer-add:enabled')).click();
  (await find(`${tools} button.service-start:enabled`)).click();
  const picker=await find(`${tools} .service-picker[aria-busy=false]`);
  if (picker.scrollWidth>picker.clientWidth+1 || !picker.clientWidth) throw new Error('Service picker does not fit');
  if (hasServices) {
    const list=await find(`${tools} .service-picker select:enabled`) as HTMLSelectElement;
    if (list.value!=='-1' || list.options.length!==3) throw new Error('Unexpected default service');
    if (select) {
      const drive=await find(`${tools} .service-picker option`,'system.ai.google_drive') as HTMLOptionElement;
      list.value=drive.value;
      list.dispatchEvent(new Event('change',{bubbles:true}));
      await find('.composer .service-grant','system.ai.google_drive');
      (await find(`${tools} button[aria-label="一覧を更新"]:enabled`)).click();
      await waitFor(()=>!list.disabled && list.value===drive.value);
      await find('.composer .service-grant','system.ai.google_drive');
    }
  } else await find(`${tools} small`,'設定で Databricks');
  (await find(`${tools} .service-manage:enabled`)).click();
}

export async function checkRemovedService(find:Find, waitFor:Wait) {
  if (!document.querySelector('.chat-options:popover-open')) (await find('.composer-add:enabled')).click();
  const picker='.chat-options:popover-open .service-picker';
  const field=await find('.composer textarea[aria-label="質問"]') as HTMLTextAreaElement;
  const select=await find(`${picker} select:enabled`) as HTMLSelectElement;
  if (select.value!=='removed') throw new Error('Re-enabled service selected without consent');
  await find('.composer button.primary:disabled','質問を送信');
  const history=Array.from(document.querySelectorAll('.chat article'),article=>article.textContent);
  field.dispatchEvent(new KeyboardEvent('keydown',{key:'Enter',metaKey:true,bubbles:true,cancelable:true}));
  (await find(`${picker} button:enabled`,'選択を解除')).click();
  await waitFor(()=>select.value==='-1');
  await find('.composer button.primary:enabled','質問を送信');
  const current=Array.from(document.querySelectorAll('.chat article'),article=>article.textContent);
  if (JSON.stringify(history)!==JSON.stringify(current)) throw new Error('Unexpected message after connection changes');
  if (!field.isConnected || field.value!=='個人の下書き') throw new Error('Lost draft after connection changes');
}
