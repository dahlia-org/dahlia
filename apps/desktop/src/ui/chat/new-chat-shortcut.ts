export function watchNewChat(changes:EventTarget,start:()=>void) {
  let composing=false;
  const begin=()=>{composing=true;};
  const end=()=>{composing=false;};
  const command=()=>{if (!composing) start();};
  function shortcut(event:KeyboardEvent) {
    if (!event.metaKey || !event.shiftKey || event.altKey || event.ctrlKey || event.key.toLowerCase()!=="n" ||
      event.defaultPrevented || event.repeat || event.isComposing || event.keyCode===229) return;
    event.preventDefault();
    command();
  }
  changes.addEventListener("newChat",command);
  window.addEventListener("keydown",shortcut);
  window.addEventListener("compositionstart",begin);
  window.addEventListener("compositionend",end);
  window.addEventListener("blur",end);
  return ()=>{
    changes.removeEventListener("newChat",command);
    window.removeEventListener("keydown",shortcut);
    window.removeEventListener("compositionstart",begin);
    window.removeEventListener("compositionend",end);
    window.removeEventListener("blur",end);
  };
}
