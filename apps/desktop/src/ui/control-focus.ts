const controls = "button,summary,select,input[type=checkbox],input[type=radio],[role=tab]";
const typing = "input:not([type=checkbox],[type=radio],[type=button],[type=submit],[type=reset],[type=range]),textarea,[contenteditable=true]";

// WebKit leaves clicked buttons unfocused, so dialogs and popovers would return focus to the nearest focusable container.
// Text fields keep focus as they always have in WebKit.
export function focusClickedControls(target: Document = document) {
  let kept = false;
  target.addEventListener("mousedown", event => { kept = event.defaultPrevented; });
  target.addEventListener("click", event => {
    const prevented = kept;
    kept = false;
    const control = event.target instanceof Element ? event.target.closest<HTMLElement>(controls) : null;
    const active = target.activeElement;
    if (prevented || !control || control.tabIndex < 0 || control.matches(":disabled") || control === active || active?.matches(typing)) return;
    control.focus({preventScroll: true});
  }, true);
}
