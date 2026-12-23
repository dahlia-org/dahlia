import { useLayoutEffect, useRef, useState, type KeyboardEvent } from "react";
import type { ThreadGroup } from "./thread-selection";

export function useThreadDisclosure(group:ThreadGroup,sidebar:boolean,searching:boolean,clear:()=>void) {
  const [expanded,expand]=useState(group==="chat" || searching || (!sidebar && group==="archived"));
  const button=useRef<HTMLButtonElement>(null);
  const previousOffset=useRef<number|undefined>(undefined);
  const pinned=sidebar && group==="settled";

  function toggle() {
    if (pinned && !expanded) previousOffset.current=button.current?.closest("nav")?.scrollTop;
    clear();
    expand(!expanded);
  }

  useLayoutEffect(()=>{
    if (!pinned) return;
    const list=button.current?.closest("nav");
    if (!list) return;
    if (expanded) button.current?.scrollIntoView({block:"start"});
    else if (previousOffset.current!==undefined) {
      list.scrollTop=previousOffset.current;
      previousOffset.current=undefined;
    }
  },[pinned,expanded]);

  function onKeyDown(event:KeyboardEvent) {
    if (!sidebar || event.defaultPrevented || event.nativeEvent.isComposing || event.keyCode===229 ||
        event.metaKey || event.ctrlKey || event.altKey || event.shiftKey) return;
    const collapse=event.key==="ArrowLeft" && expanded;
    const open=event.key==="ArrowRight" && !expanded && event.target===button.current;
    if (!collapse && !open) return;
    event.preventDefault();
    button.current?.focus({preventScroll:pinned});
    toggle();
  }

  return {button,expanded,toggle,onKeyDown};
}
