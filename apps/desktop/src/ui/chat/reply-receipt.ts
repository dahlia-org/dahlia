const dwell=350;
const retries=[500,1500,4000];

export function readableFraction(height:number,viewport:number) {
  if (height<=0 || viewport<=0) return 1;
  return Math.min(1,Math.max(32,Math.min(height,viewport)/2)/height);
}

function schedule(delay:number,run:()=>void) {
  const timer=setTimeout(run,delay);
  return ()=>clearTimeout(timer);
}

export function replyReceipt(readable:()=>boolean,send:()=>Promise<void>,later=schedule) {
  let finished=false;
  let sending=false;
  let failures=0;
  let cancel:(()=>void)|undefined;

  function refresh() {
    if (finished) return;
    if (!readable()) {
      cancel?.();
      cancel=undefined;
      failures=0;
      return;
    }
    if (sending || cancel) return;
    const delay=failures===0 ? dwell : retries[failures-1];
    if (delay!==undefined) cancel=later(delay,attempt);
  }

  async function attempt() {
    cancel=undefined;
    if (finished || !readable()) return;
    sending=true;
    try {
      await send();
      finished=true;
    } catch {
      failures++;
    } finally {
      sending=false;
      refresh();
    }
  }

  return {refresh,dispose(){ finished=true; cancel?.(); }};
}
