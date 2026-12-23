import { useEffect, useRef, useState } from "react";
import { microphoneTestSeconds, type MicrophoneTestRequests, type MicrophoneTestStatus, type TestInput } from "../../contract/microphone-test";
import type { RequestClient } from "../../contract/request";
import { requestError } from "../language";

type Session = {id:string; timer?:number; started:Promise<void>};

export function useMicrophoneTest(api:RequestClient<MicrophoneTestRequests>, blocked:boolean) {
  const current=useRef<Session | undefined>(undefined);
  const [status,show]=useState<MicrophoneTestStatus>();
  const [error,report]=useState("");
  const [stopping,setStopping]=useState(false);

  function release() {
    const session=current.current;
    if (!session) return;
    current.current=undefined;
    window.clearTimeout(session.timer);
    return session.started.then(()=>api.stopMicrophoneTest({id:session.id}),()=>{});
  }

  useEffect(()=>{
    function reset() {
      void release()?.catch(()=>{});
      show(undefined);
      report("");
    }
    if (blocked) reset();
    window.addEventListener("pagehide",reset);
    return ()=>{window.removeEventListener("pagehide",reset);void release()?.catch(()=>{});};
  },[api,blocked]);

  async function refresh(session:Session) {
    try {
      const snapshot=await api.microphoneTestStatus({id:session.id});
      if (current.current!==session) return;
      if (!snapshot?.remaining) {
        current.current=undefined;
        show(last=>snapshot ?? (last && {...last,remaining:0}));
        return;
      }
      show(snapshot);
      session.timer=window.setTimeout(()=>void refresh(session),125);
    } catch (reason) {
      if (current.current!==session) return;
      void release()?.catch(()=>{});
      show(undefined);
      report(requestError(reason));
    }
  }

  function start(input:TestInput) {
    if (current.current || blocked || stopping) return;
    const id=crypto.randomUUID();
    const session={id,started:api.startMicrophoneTest({...input,id})};
    current.current=session;
    report("");
    show({remaining:microphoneTestSeconds});
    void session.started.then(()=>{
      if (current.current===session) void refresh(session);
    },reason=>{
      if (current.current!==session) return;
      current.current=undefined;
      show(undefined);
      report(requestError(reason));
    });
  }

  async function stop() {
    setStopping(true);
    try { await release(); }
    catch (reason) { report(requestError(reason)); }
    finally {
      show(last=>last && {...last,remaining:0});
      setStopping(false);
    }
  }

  return {start,stop,stopping,status,error,clear:()=>{ show(undefined);report(""); }};
}
