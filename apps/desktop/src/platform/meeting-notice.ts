import type { MeetingNotice, MeetingNoticeAction } from "../contract/meeting-notification";

export function nativeMeetingNotice(helper:string) {
  return async (notice:MeetingNotice, signal:AbortSignal):Promise<MeetingNoticeAction> => {
    signal.throwIfAborted();
    const child = Bun.spawn([helper,"meeting-notice"],{stdin:"pipe",stdout:"pipe",stderr:"ignore"});
    function terminate() {
      if (child.exitCode === null && child.signalCode === null) child.kill();
    }
    signal.addEventListener("abort",terminate,{once:true});
    const timeout = setTimeout(terminate,10_000);
    try {
      child.stdin.write(JSON.stringify(notice)+"\n");
      await child.stdin.flush();
      const reader = child.stdout.getReader();
      const decoder = new TextDecoder();
      let buffer = "";
      for (;;) {
        const {done,value} = await reader.read();
        if (done) break;
        buffer += decoder.decode(value,{stream:true});
        if (buffer.length > 64) throw new Error("Invalid meeting notification response");
        if (buffer.startsWith("ready\n")) clearTimeout(timeout);
      }
      const action = notice.actions.find(option=>buffer===`ready\n${option.action}\n`);
      if (!action || await child.exited !== 0) throw new Error("Meeting notification unavailable");
      signal.throwIfAborted();
      return action.action;
    } finally {
      clearTimeout(timeout);
      signal.removeEventListener("abort",terminate);
      terminate();
      await child.exited;
    }
  };
}
