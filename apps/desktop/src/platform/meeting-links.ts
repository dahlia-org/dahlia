import { isMeetingApplication, type MeetingApplication } from "../contract/meeting-links";
import { isWindowTarget, type WindowTarget } from "../contract/media";

export type MeetingWindowSearch = (signal: AbortSignal, select: (target: WindowTarget | null) => void) => Promise<void>;

async function readWindows(stream: ReadableStream<Uint8Array>, signal: AbortSignal, select: Parameters<MeetingWindowSearch>[1]) {
  const reader = stream.getReader();
  const decoder = new TextDecoder();
  let pending = "";
  let opened = false;
  while (!signal.aborted) {
    const {done, value} = await reader.read();
    if (done) break;
    const lines = (pending + decoder.decode(value, {stream:true})).split("\n");
    pending = lines.pop()!;
    if (pending.length > 128) throw new Error("会議ウィンドウを確認できませんでした。");
    for (const line of lines) {
      const target:unknown = JSON.parse(line);
      if (target !== null && (!opened || !isWindowTarget(target))) throw new Error("会議ウィンドウを確認できませんでした。");
      opened = true;
      if (!signal.aborted) select(target && {id:target.id, pid:target.pid});
    }
  }
  if (!opened || pending || decoder.decode()) throw new Error("リンクを開けませんでした。");
}

export function meetingApplications(helper:string) {
  async function list():Promise<MeetingApplication[]> {
    try {
      const process = Bun.spawn([helper,"meeting-applications"],{stdout:"pipe",stderr:"ignore",signal:AbortSignal.timeout(10_000)});
      const [code,items] = await Promise.all([process.exited,new Response(process.stdout).json()]);
      if (code===0 && Array.isArray(items)) return items.filter(isMeetingApplication);
    } catch {}
    throw new Error("会議リンクを開くアプリを取得できませんでした。");
  }

  async function open(url:string, applications:string[]) {
    const stdin = new TextEncoder().encode(JSON.stringify({url,applications}));
    const process = Bun.spawn([helper,"open-meeting"],{stdin,stdout:"pipe",stderr:"ignore",signal:AbortSignal.timeout(60_000)});
    const [code,result] = await Promise.all([process.exited,new Response(process.stdout).text()]);
    if (code!==0 || result!=="true" && result!=="false") throw new Error("リンクを開けませんでした。");
    return result==="true";
  }
  function follow(url: string, applications: string[]): MeetingWindowSearch {
    return async (signal, select) => {
      const stdin = new TextEncoder().encode(JSON.stringify({url,applications}));
      const lifetime = AbortSignal.any([signal, AbortSignal.timeout(95_000)]);
      const child = Bun.spawn([helper,"follow-meeting"],{stdin,stdout:"pipe",stderr:"ignore",signal:lifetime});
      try {
        await readWindows(child.stdout, lifetime, select);
        if (await child.exited || lifetime.aborted) throw new Error("会議ウィンドウを確認できませんでした。");
      } finally {
        if (child.exitCode === null) child.kill();
      }
    };
  }

  return {list,open,follow};
}
