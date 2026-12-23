import { useEffect, useEffectEvent, useState } from "react";

export function useRecordingPreview<Result>(request: (input:{recording:string})=>Promise<Result>, recording:string, interval:number) {
  const [preview,setPreview] = useState<Result>();
  const read = useEffectEvent(() => request({recording}));
  useEffect(() => {
    let closed = false;
    let pending = false;
    let timer: ReturnType<typeof setTimeout>;
    async function poll() {
      clearTimeout(timer);
      if (closed || pending || document.hidden) return;
      pending = true;
      try {
        const result = await read();
        if (!closed && !document.hidden) setPreview(() => result);
      } catch {
        if (!closed) setPreview(undefined);
      } finally {
        pending = false;
        if (!closed && !document.hidden) timer = setTimeout(poll,interval);
      }
    }
    document.addEventListener("visibilitychange",poll);
    void poll();
    return () => {
      closed = true;
      clearTimeout(timer);
      document.removeEventListener("visibilitychange",poll);
    };
  },[recording,interval]);
  return preview;
}
