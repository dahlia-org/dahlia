import { microphoneTestSeconds, type MicrophoneResult, type MicrophoneTestRequests, type TestInput } from "../contract/microphone-test";
import { speechLocale } from "../contract/recognition";
import type { Handlers } from "../contract/request";

type Capture = (options:TestInput, signal:AbortSignal, publish:(change:MicrophoneResult)=>void)=>Promise<void>;
type Session = {
  id:string; controller:AbortController; deadline:number; result:MicrophoneResult;
  lease?:ReturnType<typeof setTimeout>; pending?:Promise<void>;
};

export function microphoneTests(capture:Capture, blocked:()=>boolean) {
  let current:Session | undefined;
  let closing=false;

  function stop(session=current) {
    if (!session || session!==current) return;
    clearTimeout(session.lease);
    session.result={};
    session.controller.abort();
    if (!session.pending) current=undefined;
    return session.pending;
  }

  function renew(session:Session) {
    clearTimeout(session.lease);
    session.lease=setTimeout(()=>void stop(session),Math.min(3000,session.deadline-performance.now()));
  }

  const requests:Handlers<MicrophoneTestRequests>={
    startMicrophoneTest({id,microphone,locale}) {
      if (closing || blocked()) throw new Error("録音と文字起こしを完了してください。");
      if (current?.pending) throw new Error("マイクテストが終了してからもう一度お試しください。");
      if (typeof id!=="string" || !/^[\da-f-]{36}$/i.test(id) || !speechLocale(locale) ||
          typeof microphone!=="string" || microphone.length>1024 || microphone.includes("\0")) {
        throw new Error("マイクと言語を選び直してください。");
      }
      stop();
      const session:Session={id,controller:new AbortController(),deadline:performance.now()+microphoneTestSeconds*1000,result:{}};
      current=session;
      renew(session);
      const {signal}=session.controller;
      session.pending=capture({microphone,locale},signal,change=>{
        if (!signal.aborted) Object.assign(session.result,change);
      }).catch(()=>{
        if (!signal.aborted) session.result={failure:"input"};
      }).finally(()=>{
        session.pending=undefined;
        if (signal.aborted && current===session) current=undefined;
      });
    },
    microphoneTestStatus({id}) {
      if (!current || current.id!==id || current.controller.signal.aborted) return null;
      const remaining=Math.max(0,Math.ceil((current.deadline-performance.now())/1000));
      if (!current.pending || !remaining || current.result.failure) {
        const result={...current.result,remaining:0};
        void stop();
        return result;
      }
      renew(current);
      return {...current.result,remaining};
    },
    stopMicrophoneTest({id}) { if (current?.id===id) return stop(); },
  };
  return {requests,stop:()=>stop(),get busy(){return !!current?.pending;},shutdown(){closing=true;return stop();}};
}
