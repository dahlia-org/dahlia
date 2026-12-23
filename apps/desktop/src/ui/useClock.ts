import { useSyncExternalStore } from "react";

type Page=EventTarget & Pick<Document,"visibilityState">;

function every(delay:number,refresh:()=>void) {
  const timer=setInterval(refresh,delay);
  return ()=>clearInterval(timer);
}

export function visibleClock(period:number,page:()=>Page=()=>document,repeat=every) {
  const listeners=new Set<()=>void>();
  let now:number|undefined;
  let stop:(()=>void)|undefined;

  function refresh() {
    now=Date.now();
    for (const listener of listeners) listener();
  }
  function visibilityChanged() {
    stop?.();
    stop=undefined;
    if (page().visibilityState==="visible") {
      stop=repeat(period,refresh);
      refresh();
    }
  }
  function subscribe(listener:()=>void) {
    if (!listeners.size) {
      page().addEventListener("visibilitychange",visibilityChanged);
      visibilityChanged();
    }
    listeners.add(listener);
    return ()=>{
      listeners.delete(listener);
      if (listeners.size) return;
      page().removeEventListener("visibilitychange",visibilityChanged);
      stop?.();
      stop=undefined;
      now=undefined;
    };
  }
  return {subscribe,read:()=>now ??= Date.now()};
}

const clocks={second:visibleClock(1000),minute:visibleClock(60_000)};

export function useClock(unit:keyof typeof clocks) {
  const clock=clocks[unit];
  return useSyncExternalStore(clock.subscribe,clock.read);
}
