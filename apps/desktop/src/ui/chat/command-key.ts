export function watchCommandKey(setPressed:(pressed:boolean)=>void) {
  const sync=(event:KeyboardEvent)=>setPressed(event.metaKey);
  const clear=()=>setPressed(false);
  window.addEventListener("keydown",sync,true);
  window.addEventListener("keyup",sync,true);
  window.addEventListener("blur",clear);
  return ()=>{
    window.removeEventListener("keydown",sync,true);
    window.removeEventListener("keyup",sync,true);
    window.removeEventListener("blur",clear);
    clear();
  };
}
