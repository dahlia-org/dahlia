import { useEffect, useState } from "react";
import type { ChatClient } from "../../contract/chat-window";
import type { ChatAddress } from "../../contract/chat-queue";
import type { ChatCursor } from "../../contract/chat-progress";
import type { LiveWork } from "../../contract/chat-work";

export function useReply(api:ChatClient, {id,scope,thread}:ChatAddress,runId:string) {
  const [text,setText] = useState("");
  const [work,showWork]=useState<LiveWork>();
  const [error,fail] = useState("");
  useEffect(()=>{
    setText("");
    showWork(undefined);
    fail("");
    let active = true, timer:ReturnType<typeof setTimeout>, cursor:ChatCursor|undefined;
    async function read() {
      let delay=250;
      try {
        const page=await api.chatProgress({id,scope,thread,cursor});
        if (!active) return;
        fail("");
        if (!page || page.attempt!==runId) {
          cursor=undefined;
          setText("");
          showWork(undefined);
        } else {
          showWork(previous=>previous?.revision===page.work?.revision ? previous : page.work);
          cursor={attempt:page.attempt,offset:page.offset+page.text.length};
          if (!page.offset) setText(page.text);
          else if (page.text) setText(previous=>previous+page.text);
          if (page.more) delay=0;
        }
      } catch (reason) {
        if (!active) return;
        fail(String(reason));
        delay=1000;
      }
      timer=setTimeout(()=>void read(),delay);
    }
    void read();
    return ()=>{active=false;clearTimeout(timer);};
  },[api,id,scope,thread,runId]);
  return {text,error,work};
}
