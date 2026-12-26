export async function exerciseMemory(
  find:(selector:string,text?:string)=>Promise<HTMLElement>,
  waitFor:(check:()=>boolean)=>Promise<void>,
) {
  const disclosure='.chat .chat-disclosure';
  await find(disclosure,'メモリー');
  (await find('.agent-sidebar-row [aria-label="記録係 の操作"]')).click();
  (await find('.agent-row-menu:popover-open button','Agent の設定')).click();
  const time=await find('.agent-panel-settings .agent-dream-time input[type=time]') as HTMLInputElement;
  if (time.value!=="04:00") throw new Error("Unexpected default review time");
  Object.getOwnPropertyDescriptor(HTMLInputElement.prototype,"value")!.set!.call(time,"08:35");
  time.dispatchEvent(new Event("input",{bubbles:true}));
  await waitFor(()=>time.value==="08:35" && !document.querySelector(".panel-save"));
  (await find('.agent-panel-settings [data-detail="Memory"]')).click();
  await find('.memory-options .agent-instructions','MEMORY.md');
  (await find('#agent-panel-tasks')).click();
  await find(disclosure,'メモリー');
}
